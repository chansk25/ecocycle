"""Conservative, fixed-camera before/after test against an operator-confirmed empty tray."""
import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import tempfile
import threading

import cv2
import numpy as np

from hardware import Board, HardwareError, capture_inner


def reference_path(config):
    identity = config["url"].rstrip("/") + "|" + config["device_token"].split(".")[0]
    directory = Path(os.getenv("LOCALAPPDATA") or Path.home()) / "EcoCycle" / "station"
    return directory / (hashlib.sha256(identity.encode()).hexdigest()[:24] + ".empty-tray.npz")


def decode(photo):
    raw = base64.b64decode(photo, validate=True)
    if len(raw) > 256 * 1024:
        raise ValueError("Oversized tray image")
    image = cv2.imdecode(np.frombuffer(raw, np.uint8), cv2.IMREAD_COLOR)
    if image is None or min(image.shape[:2]) < 120:
        raise ValueError("Unreadable tray image")
    return image


def working_frame(image):
    h, w = image.shape[:2]
    scale = min(1, 400 / max(h, w))
    return cv2.resize(image, (round(w * scale), round(h * scale)), interpolation=cv2.INTER_AREA)


def tray_slice(roi, image):
    x0, y0, x1, y1 = roi
    if not (0 <= x0 < x1 <= 1 and 0 <= y0 < y1 <= 1 and (x1-x0)*(y1-y0) >= 0.20):
        raise ValueError("Frame the entire tray so it covers at least one fifth of the image")
    h, w = image.shape[:2]
    return np.s_[round(h*y0):round(h*y1), round(w*x0):round(w*x1)]


def frame_quality(image):
    gray = cv2.cvtColor(image, cv2.COLOR_BGR2GRAY)
    # Texture and edges (e.g. the tray rim) are needed to distinguish a clear
    # tray from a covered lens or a smooth, out-of-focus image.
    sharpness = cv2.Laplacian(gray, cv2.CV_32F).var()
    acceptable = (22 <= np.median(gray) <= 235 and gray.std() >= 8 and sharpness >= 12
                  and np.mean((gray < 5) | (gray > 250)) <= 0.30)
    return acceptable, float(sharpness)


def change_mask(reference, frame):
    # A small camera-wide exposure offset is common after reopening a C270.
    # Reject bigger changes rather than normalizing an occlusion into the background.
    delta = frame.astype(np.int16) - reference.astype(np.int16)
    shift = np.median(delta.reshape(-1, 3), axis=0)
    if np.max(np.abs(shift)) > 12:
        return None
    delta = cv2.GaussianBlur((delta - shift).astype(np.float32), (3, 3), 0)
    magnitude = np.abs(delta).max(axis=2)
    if np.mean(magnitude) > 21:
        return None
    return cv2.morphologyEx((magnitude > 17).astype(np.uint8), cv2.MORPH_OPEN,
                            np.ones((3, 3), np.uint8))


def components(mask):
    _, _, stats, _ = cv2.connectedComponentsWithStats(mask, connectivity=8)
    return stats[1:]


def gradients(frame):
    gray = cv2.cvtColor(frame, cv2.COLOR_BGR2GRAY)
    gray = cv2.GaussianBlur(gray, (5, 5), 1)
    return np.dstack((cv2.Sobel(gray, cv2.CV_32F, 1, 0), cv2.Sobel(gray, cv2.CV_32F, 0, 1)))


class TrayCheck:
    def __init__(self, reference, roi, site="installed"):
        self.site = site
        self.shape = reference.shape
        self.reference = working_frame(reference)
        self.area = tray_slice(roi, self.reference)
        # Judge focus using fixed scene edges as well as the tray surface itself;
        # a plain interior often has much less texture than its rim.
        valid, self.sharpness = frame_quality(self.reference)
        light = cv2.cvtColor(self.reference[self.area], cv2.COLOR_BGR2GRAY)
        if np.mean((light < 5) | (light > 250)) > 0.30 or not 22 <= np.median(light) <= 235:
            valid = False
        if not valid:
            raise ValueError("Empty tray image is too dark, bright, featureless, or out of focus")
        self.outside = np.ones(self.reference.shape[:2], dtype=bool)
        self.outside[self.area] = False
        border = self.outside.copy()
        # Include the outer frame even when the selected ROI fills the image.
        band = max(3, round(min(border.shape) * 0.07))
        border[:band] = border[-band:] = True
        border[:, :band] = border[:, -band:] = True
        ref_grad = gradients(self.reference)
        self.anchors = border & (np.linalg.norm(ref_grad, axis=2) >= 26)
        if self.anchors.sum() < 60:
            raise ValueError("Include a fixed tray rim or contrasting marks at the image edge, then retry")
        self.anchor_grad = ref_grad[self.anchors]

    def compare(self, image):
        if image.shape != self.shape:
            return None
        frame = working_frame(image)
        good, sharpness = frame_quality(frame)
        if not good or sharpness < self.sharpness * 0.55:
            return None
        live_grad = gradients(frame)[self.anchors]
        alignment = np.sum(live_grad * self.anchor_grad, axis=1) / np.sum(self.anchor_grad**2, axis=1)
        # Offsets, defocus and covered lenses lose the direction or strength of
        # these particular edges. Unrelated texture elsewhere cannot replace them.
        if np.mean((alignment > 0.50) & (alignment < 1.80)) < 0.65:
            return None
        mask = change_mask(self.reference, frame)
        if mask is None:
            return None
        if np.count_nonzero(self.outside) >= 100:
            outside_changes = np.where(self.outside, mask, 0).astype(np.uint8)
            background_regions = components(outside_changes)
            if (outside_changes[self.outside].mean() > 0.01 or
                    any(row[cv2.CC_STAT_AREA] > 0.002 * mask.size for row in background_regions)):
                return None
        return mask[self.area]

    def focus_item(self, image):
        """Crop one isolated foreground item from the original camera frame."""
        mask = self.compare(image)
        if mask is None:
            return None
        regions = [row for row in components(mask)
                   if row[cv2.CC_STAT_AREA] >= max(24, mask.size * 0.001)]
        if len(regions) != 1:
            return None
        x, y, w, h, size = map(int, regions[0])
        if (size < max(80, mask.size * 0.003) or x == 0 or y == 0 or
                x + w == mask.shape[1] or y + h == mask.shape[0]):
            return None

        frame_height, frame_width = image.shape[:2]
        ref_height, ref_width = self.reference.shape[:2]
        row_slice, col_slice = self.area
        left = (col_slice.start + x) * frame_width / ref_width
        top = (row_slice.start + y) * frame_height / ref_height
        width = w * frame_width / ref_width
        height = h * frame_height / ref_height
        padding = max(12, round(max(width, height) * 0.30))
        return image[max(0, int(top) - padding):min(frame_height, int(np.ceil(top + height)) + padding),
                     max(0, int(left) - padding):min(frame_width, int(np.ceil(left + width)) + padding)]

    @staticmethod
    def looks_clear(mask):
        if mask is None or mask.mean() > 0.002:
            return False
        return all(row[cv2.CC_STAT_AREA] < max(10, mask.size * 0.0006) for row in components(mask))

    def classify(self, before_photo, after_photo):
        if not before_photo or not after_photo or before_photo == after_photo:
            return "uncertain"
        before = self.compare(decode(before_photo))
        after = self.compare(decode(after_photo))
        if before is None or after is None:
            return "uncertain"
        # There must have been a clearly visible item on this particular part
        # of this tray. A matched mouse elsewhere in the webcam view is insufficient.
        regions = components(before)
        if len(regions) == 0 or before.mean() > 0.45:
            return "uncertain"
        x, y, w, h, size = max(regions, key=lambda row: row[cv2.CC_STAT_AREA])
        if (size < max(80, before.size * 0.005) or x < 2 or y < 2 or
                x + w >= before.shape[1] - 1 or y + h >= before.shape[0] - 1):
            return "uncertain"
        if self.looks_clear(after):
            return "empty"
        if any(row[cv2.CC_STAT_AREA] >= max(40, after.size * 0.003) for row in components(after)):
            return "occupied"
        return "uncertain"

    @classmethod
    def load(cls, path, inner):
        with np.load(path, allow_pickle=False) as saved:
            if int(saved["version"]) != 1 or int(saved["camera"]) != inner:
                raise ValueError("Empty reference requires recalibration for this camera")
            return cls(saved["reference"], tuple(saved["roi"]), str(saved["site"]))


def calibrate(config, roi=None, source_jpeg=None, site="installed", board=None):
    inner = config["inner"]
    def take_frame():
        try:
            if board:
                board.set_tray_light(True)
            return decode(capture_inner(inner))
        finally:
            if board:
                board.set_tray_light(False)

    if source_jpeg is not None:
        # Import an explicitly confirmed single desk photo without opening another camera.
        if site != "desk":
            raise ValueError("Single-photo import is only available for a provisional desk setup")
        reference = decode(base64.b64encode(Path(source_jpeg).read_bytes()))
    else:
        reference = take_frame()
    if roi is None:
        message = "Select entire empty tray including rim - ENTER to save, ESC to cancel"
        try:
            x, y, w, h = cv2.selectROI(message, reference, showCrosshair=True)
        finally:
            cv2.destroyAllWindows()
        if w == 0 or h == 0:
            raise ValueError("Calibration canceled")
        height, width = reference.shape[:2]
        roi = (x/width, y/height, (x+w)/width, (y+h)/height)
    checker = TrayCheck(reference, roi)
    # Reopen the camera, as the live station does, to check that a second empty
    # exposure matches. Never install a reference taken from an unstable camera.
    if source_jpeg is None:
        repeat = checker.compare(take_frame())
        if not checker.looks_clear(repeat):
            raise ValueError("Empty views differ. Fix camera and lighting, keep hands clear, then retry")
    path = reference_path(config)
    path.parent.mkdir(exist_ok=True, parents=True)
    staged = None
    try:
        with tempfile.NamedTemporaryFile(suffix=".npz", dir=path.parent, delete=False) as f:
            staged = Path(f.name)
            np.savez_compressed(f, reference=reference, camera=inner, roi=roi, version=1, site=site)
        os.replace(staged, path)
    finally:
        if staged is not None:
            staged.unlink(missing_ok=True)
    print(f"Empty tray reference saved for this station ({site}).", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Calibrate the empty tray with the station stopped.")
    parser.add_argument("--config", required=True, type=Path)
    parser.add_argument("--roi", type=float, nargs=4, metavar=("LEFT", "TOP", "RIGHT", "BOTTOM"),
                        help="Fractional image bounds of the entire tray for confirmed, headless installs")
    parser.add_argument("--confirmed-empty", action="store_true")
    parser.add_argument("--source-jpeg", type=Path, help="Exact operator-reviewed empty inner-camera JPEG for a desk test")
    parser.add_argument("--site", choices=("desk", "installed"), default="installed")
    args = parser.parse_args()
    if not args.confirmed_empty and input("Tray empty, in home position, hands clear? Type EMPTY: ").strip() != "EMPTY":
        raise SystemExit("Calibration canceled")
    config = json.loads(args.config.read_text(encoding="utf-8-sig"))
    board = thread = None
    stop = threading.Event()
    try:
        if args.source_jpeg is None:
            board = Board(config.get("port", "COM7"), stop)
            thread = threading.Thread(target=board.run, daemon=True)
            thread.start()
            with board.lock:
                if not board.lock.wait_for(lambda: board.sample()[0], timeout=10):
                    raise HardwareError("No ESP32 response for tray lighting; check the USB connection")
        calibrate(config, args.roi, args.source_jpeg, args.site, board)
    except (ValueError, OSError, HardwareError, cv2.error) as exc:
        raise SystemExit(str(exc))
    finally:
        stop.set()
        if thread:
            thread.join(1.5)
