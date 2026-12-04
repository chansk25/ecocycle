"""Conservative, fixed-camera before/after test against an operator-confirmed empty tray."""
import argparse
import base64
import hashlib
import json
import math
import os
from pathlib import Path
import tempfile
import threading
from zipfile import BadZipFile

import cv2
import numpy as np

from hardware import Board, HardwareError, capture_inner


MAX_SAVED_VIEWS = 5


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


def exposure_issue(gray):
    median = np.median(gray)
    dark = gray < 5
    bright = gray > 250
    if median < 22 or dark.mean() > 0.30:
        return "is too dark. Add light that reaches the inside of the tray."
    if median > 235 or bright.mean() > 0.30:
        return "is too bright. Move the external light away or reduce glare."
    if (dark | bright).mean() > 0.30:
        return "has too much glare and shadow. Use more even light across the tray."
    return None


def frame_quality(image):
    gray = cv2.cvtColor(image, cv2.COLOR_BGR2GRAY)
    # Texture and edges (e.g. the tray rim) are needed to distinguish a clear
    # tray from a covered lens or a smooth, out-of-focus image.
    sharpness = cv2.Laplacian(gray, cv2.CV_32F).var()
    issue = exposure_issue(gray)
    if issue is None and (gray.std() < 8 or sharpness < 12):
        issue = "does not show clear tray edges. Check camera focus and keep the camera still."
    return issue, float(sharpness)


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


def local_contrast(gray):
    signal = gray.astype(np.float32)
    return signal - cv2.GaussianBlur(signal, (0, 0), 5)


def _saved_views(saved):
    for index in range(MAX_SAVED_VIEWS):
        suffix = f"_{index}" if index else ""
        if index and f"reference{suffix}" not in saved:
            break
        view = {key: saved[f"{key}{suffix}"] for key in ("reference", "roi")}
        if f"ambient_reference{suffix}" in saved:
            view["ambient_reference"] = saved[f"ambient_reference{suffix}"]
        yield view


def _tray_outcome(results):
    best = "uncertain"
    for outcome in results:
        if outcome == "occupied":
            return outcome
        if outcome == "empty":
            best = outcome
    return best


class TrayCheck:
    def __init__(self, reference, roi, site="installed"):
        self.site = site
        self.ambient = None
        self.previous_views = ()
        self.shape = reference.shape
        self.reference = working_frame(reference)
        self.area = tray_slice(roi, self.reference)
        # Judge focus using fixed scene edges as well as the tray surface itself;
        # a plain interior often has much less texture than its rim.
        issue, self.sharpness = frame_quality(self.reference)
        light = cv2.cvtColor(self.reference[self.area], cv2.COLOR_BGR2GRAY)
        issue = exposure_issue(light) or issue
        if issue:
            raise ValueError(f"Empty tray photo {issue}")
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
        rows, cols = self.area
        rim = np.ones(self.reference.shape[:2], dtype=np.uint8)
        # Include the immediate rim around the selection, but exclude the working surface.
        rim[rows.start + 12:rows.stop - 12, cols.start + 12:cols.stop - 12] = 0
        edges = (rim & (np.linalg.norm(ref_grad, axis=2) >= 26)).astype(np.uint8)
        self._rim_mask = cv2.dilate(edges, np.ones((7, 7), np.uint8))
        # Moving the camera reveals new pixels at the outer edge of the image.
        self._rim_mask[:12] = self._rim_mask[-12:] = 0
        self._rim_mask[:, :12] = self._rim_mask[:, -12:] = 0
        self._reference_gray = cv2.cvtColor(self.reference, cv2.COLOR_BGR2GRAY)
        self._reference_color = cv2.cvtColor(self.reference, cv2.COLOR_BGR2LAB)[:, :, 1:]
        self._rim_patches = []
        detail = local_contrast(self._reference_gray)
        height, width = detail.shape
        for y in range(12, height - 55, 36):
            for x in range(12, width - 55, 36):
                region = np.s_[y:y + 42, x:x + 42]
                patch = detail[region]
                if (self.outside[region].mean() >= 0.75 and
                        np.count_nonzero(self._rim_mask[region]) >= 45 and patch.std() >= 3):
                    self._rim_patches.append((x, y, patch))

    def compare(self, image):
        if image.shape != self.shape:
            return None
        return self._compare_frame(working_frame(image))

    def _compare_frame(self, frame):
        issue, sharpness = frame_quality(frame)
        if issue or sharpness < self.sharpness * 0.55:
            return None
        return self._compare_change(frame)

    def _compare_change(self, frame):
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

    def _align_tray_frame(self, frame):
        issue, _ = frame_quality(frame)
        if issue:
            return None
        gray = cv2.cvtColor(frame, cv2.COLOR_BGR2GRAY)
        try:
            score, transform = cv2.findTransformECC(
                self._reference_gray, gray, np.eye(2, 3, dtype=np.float32),
                cv2.MOTION_EUCLIDEAN,
                (cv2.TERM_CRITERIA_COUNT | cv2.TERM_CRITERIA_EPS, 30, 1e-4),
                self._rim_mask, 5,
            )
        except cv2.error:
            return None
        if not np.isfinite(transform).all() or not math.isfinite(score) or score < 0.72:
            return None
        height, width = gray.shape
        center = np.array([width / 2, height / 2])
        shift = transform[:, :2] @ center + transform[:, 2] - center
        angle = math.degrees(math.atan2(transform[1, 0], transform[0, 0]))
        if np.linalg.norm(shift) > 8 or abs(angle) > 2:
            return None
        rows, cols = self.area
        corners = np.array([[[x, y] for x in (cols.start, cols.stop - 1)
                             for y in (rows.start, rows.stop - 1)]], dtype=np.float32)
        mapped = cv2.transform(corners, transform)[0]
        if np.any(mapped < 1) or np.any(mapped > [width - 2, height - 2]):
            return None  # Decline if any part of the calibrated tray is out of view.
        aligned = cv2.warpAffine(
            frame, transform, (width, height), dst=self.reference.copy(),
            flags=cv2.INTER_LINEAR | cv2.WARP_INVERSE_MAP, borderMode=cv2.BORDER_TRANSPARENT,
        )
        return aligned, score

    def _foreground_under_changed_light(self, frame, *, require_color_change=False):
        # Estimate the exposure change from the fixed surround, independently
        # of any item on the tray. Larger illumination changes need calibration.
        delta = frame.astype(np.float32) - self.reference.astype(np.float32)
        if np.count_nonzero(self.outside) < 100:
            return None
        exposure = np.median(delta[self.outside], axis=0)
        if np.max(np.abs(exposure)) > 24:
            return None
        difference = cv2.GaussianBlur(delta[self.area] - exposure, (3, 3), 0)
        if require_color_change:
            # If the object obscures some rim detail, require a clear change in
            # color inside the tray. Brightness changes alone could be shadows.
            changed = np.ptp(difference, axis=2) > 32
            return cv2.morphologyEx(changed.astype(np.uint8), cv2.MORPH_OPEN,
                                    np.ones((3, 3), np.uint8))
        height, width = difference.shape[:2]
        margin = min(12, height // 10, width // 10)
        if margin < 1:
            return None
        interior = np.s_[margin:-margin, margin:-margin]

        # Lighting and shadows along the rim can change smoothly. Check for
        # sharp new boundaries there, and keep the regular pixel comparison
        # across the whole centre where an object would rest.
        rim_detail = difference - cv2.GaussianBlur(difference, (0, 0), 4)
        changed = np.abs(rim_detail).max(axis=2) > 32
        changed[interior] = np.abs(difference[interior]).max(axis=2) > 17
        return cv2.morphologyEx(changed.astype(np.uint8), cv2.MORPH_OPEN,
                                np.ones((3, 3), np.uint8))

    def _color_foreground_with_local_rim_match(self, frame):
        """Look for a colored object when uneven lighting hides part of the rim."""
        issue, _ = frame_quality(frame)
        if issue or len(self._rim_patches) < 4:
            return None
        detail = local_contrast(cv2.cvtColor(frame, cv2.COLOR_BGR2GRAY))
        matches = []
        for x, y, patch in self._rim_patches:
            window = detail[y - 8:y + 50, x - 8:x + 50]
            correlation = cv2.matchTemplate(window, patch, cv2.TM_CCOEFF_NORMED)
            _, score, _, (dx, dy) = cv2.minMaxLoc(correlation)
            if score >= 0.65:
                matches.append((x, y, dx - 8, dy - 8))
        if len(matches) < 4:
            return None

        positions = np.array(matches)
        offsets = positions[:, 2:]
        groups = np.max(np.abs(offsets[:, None] - offsets[None, :]), axis=2) <= 2
        agreement = positions[groups[groups.sum(axis=1).argmax()]]
        height, width = detail.shape
        if (len(agreement) < 4 or np.ptp(agreement[:, 0]) < width * .4 or
                np.ptp(agreement[:, 1]) < height * .35):
            return None
        dx, dy = np.rint(np.median(agreement[:, 2:], axis=0)).astype(int)
        rows, cols = self.area
        if math.hypot(dx, dy) > 8 or not (0 <= rows.start + dy < rows.stop + dy <= height and
                0 <= cols.start + dx < cols.stop + dx <= width):
            return None
        color = cv2.cvtColor(frame, cv2.COLOR_BGR2LAB)[:, :, 1:]
        transform = np.float32([[1, 0, dx], [0, 1, dy]])
        aligned = cv2.warpAffine(color, transform, (width, height),
                                 dst=self._reference_color.copy(),
                                 flags=cv2.INTER_NEAREST | cv2.WARP_INVERSE_MAP,
                                 borderMode=cv2.BORDER_TRANSPARENT)
        change = aligned.astype(np.float32) - self._reference_color
        tint = np.median(change[self.outside], axis=0)
        if np.max(np.abs(tint)) > 14:
            return None
        difference = cv2.GaussianBlur(change[self.area] - tint, (3, 3), 0)
        mask = (np.linalg.norm(difference, axis=2) > 18).astype(np.uint8)
        return cv2.morphologyEx(mask, cv2.MORPH_OPEN, np.ones((3, 3), np.uint8))

    @staticmethod
    def has_visible_item(foreground):
        if foreground is None:
            return False
        # Only a sizable region reaching beyond the rim can establish that an
        # item is visible. Small marks and shadows stay uncertain.
        height, width = foreground.shape
        margin = min(12, height // 10, width // 10)
        core = foreground[margin:-margin, margin:-margin]
        return any(area >= max(100, core.size * .025) for *_, area in components(core))

    def focus_item(self, image):
        """Crop one isolated foreground item from the original camera frame."""
        for view in (self, *self.previous_views):
            mask = view.compare(image)
            if mask is not None:
                return view._crop_item(image, mask)
        return None

    def _crop_item(self, image, mask):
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

    def _clear_under_uneven_light(self, aligned, color_changes):
        # A brighter lamp can make broad areas of the cardboard look new.
        # Require matching colors, usable focus and no new sharp boundaries
        # away from the already visible edges of the fixed rim.
        if not self.looks_clear(color_changes):
            return False
        issue, sharpness = frame_quality(aligned)
        if issue or sharpness < self.sharpness * 0.70:
            return False
        delta = aligned.astype(np.float32) - self.reference.astype(np.float32)
        detail = delta - cv2.GaussianBlur(delta, (0, 0), 3)
        changed = (np.abs(detail).max(axis=2) > 12).astype(np.uint8)
        changed = cv2.morphologyEx(changed, cv2.MORPH_OPEN, np.ones((3, 3), np.uint8))
        rim_edges = cv2.dilate(self._rim_mask, np.ones((9, 9), np.uint8))
        return self.looks_clear((changed & (rim_edges == 0))[self.area])

    def inspect(self, image):
        if self.site != "installed":
            return "uncertain"
        views = [view for view in (self, *self.previous_views) if view.shape == image.shape]
        if not views:
            return "uncertain"
        frame = working_frame(image)
        matched_empty, saw_brightness_change = False, False
        for view in views:
            outcome, color_evidence = view._inspect_view(frame)
            if color_evidence:
                return "occupied"
            matched_empty |= outcome == "empty"
            saw_brightness_change |= outcome == "occupied"
        # An empty match can explain a brightness-only difference against
        # another view. Color evidence still takes precedence.
        if matched_empty:
            return "empty"
        return "occupied" if saw_brightness_change else "uncertain"

    def _inspect_view(self, frame):
        visible_item, color_evidence = False, False
        for check in (self, self.ambient):
            if check is None or check.shape != self.shape:
                continue
            if check.looks_clear(check._compare_frame(frame)):
                return "empty", False
            alignment = check._align_tray_frame(frame)
            # This path also requires a separate local rim match, clear
            # color comparison and no new sharp boundaries inside the tray.
            can_check_uneven_light = alignment is not None and alignment[1] >= 0.92
            if alignment is not None:
                aligned, score = alignment
                # Resampling softens pixels. The fixed rim still has to pass the
                # regular gradient and foreground checks after alignment.
                if score >= 0.92 and check.looks_clear(check._compare_change(aligned)):
                    return "empty", False
                foreground = check._foreground_under_changed_light(
                    aligned, require_color_change=score < 0.90,
                )
                if score >= 0.96 and check.looks_clear(foreground):
                    return "empty", False
                if check.has_visible_item(foreground):
                    visible_item = True
                    color_evidence |= score < 0.90
            if can_check_uneven_light or not visible_item:
                color_changes = check._color_foreground_with_local_rim_match(frame)
                if can_check_uneven_light and check._clear_under_uneven_light(
                    aligned, color_changes
                ):
                    return "empty", False
                if check.has_visible_item(color_changes):
                    visible_item = color_evidence = True
        return ("occupied" if visible_item else "uncertain"), color_evidence

    def classify(self, before_photo, after_photo):
        if not before_photo or not after_photo or before_photo == after_photo:
            return "uncertain"
        before_image, after_image = decode(before_photo), decode(after_photo)
        if before_image.shape != after_image.shape:
            return "uncertain"
        before_frame, after_frame = working_frame(before_image), working_frame(after_image)
        # Keep both photos on a single calibration. An occupied result from
        # any matching view takes precedence over a clear result.
        return _tray_outcome(
            view._classify_view(before_frame, after_frame)
            for view in (self, *self.previous_views)
            if view.shape == before_image.shape
        )

    def _classify_view(self, before_frame, after_frame):
        before = self._compare_frame(before_frame)
        after = self._compare_frame(after_frame)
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
            views = _saved_views(saved)
            check = cls._from_saved_view(next(views), str(saved["site"]))
            if check.site == "installed":
                check.previous_views = tuple(cls._from_saved_view(view, check.site) for view in views)
            return check

    @classmethod
    def _from_saved_view(cls, view, site):
        roi = tuple(view["roi"])
        check = cls(view["reference"], roi, site)
        if site == "installed" and "ambient_reference" in view:
            check.ambient = cls(view["ambient_reference"], roi)
        return check


def _existing_installed_views(path, camera):
    try:
        with np.load(path, allow_pickle=False) as saved:
            if int(saved["version"]) == 1 and int(saved["camera"]) == camera and str(saved["site"]) == "installed":
                return list(_saved_views(saved))
    except (OSError, ValueError, KeyError, BadZipFile):
        # A full calibration can replace an old unreadable reference.
        pass
    return []


def calibrate(config, roi=None, source_jpeg=None, site="installed", board=None, *, ambient_only=False):
    inner = config["inner"]
    path = reference_path(config)

    def take_frame(light_on=True):
        try:
            if board:
                board.set_tray_light(light_on)
            return decode(capture_inner(inner))
        finally:
            if board and light_on:
                board.set_tray_light(False)

    previous = []
    if ambient_only:
        previous = _existing_installed_views(path, inner)
        if not previous:
            raise ValueError("Run CalibrateTray.cmd to calibrate this installed camera first.")
        current = previous.pop(0)
        reference, roi = current["reference"], tuple(current["roi"])
        site = "installed"
    elif source_jpeg is not None:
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
    if source_jpeg is None and not ambient_only:
        repeat = checker.compare(take_frame())
        if not checker.looks_clear(repeat):
            raise ValueError("Empty views differ. Fix camera and lighting, keep hands clear, then retry")
    extra = {}
    if source_jpeg is None and board and site == "installed":
        try:
            ambient = take_frame(light_on=False)
            if ambient.shape != reference.shape:
                raise ValueError("Camera image size changed. Recalibrate the tray first.")
            ambient_check = TrayCheck(ambient, roi)
            if not ambient_check.looks_clear(ambient_check.compare(take_frame(light_on=False))):
                raise ValueError("LED-off photos differ. Keep the tray empty and the camera still.")
            extra["ambient_reference"] = ambient
        except (ValueError, HardwareError, cv2.error):
            if ambient_only:
                raise
    if ambient_only and not extra:
        raise ValueError("The LED-off reference requires the connected ESP32 and inner camera.")
    if not ambient_only and site == "installed":
        previous = _existing_installed_views(path, inner)
    archive = []
    for view in previous:
        if np.array_equal(view["reference"], reference) and np.array_equal(view["roi"], roi):
            if "ambient_reference" in view:
                extra.setdefault("ambient_reference", view["ambient_reference"])
        else:
            archive.append(view)
    history = {f"{key}_{index}": value
               for index, view in enumerate(archive[:MAX_SAVED_VIEWS - 1], start=1)
               for key, value in view.items()}
    path.parent.mkdir(exist_ok=True, parents=True)
    staged = None
    try:
        with tempfile.NamedTemporaryFile(suffix=".npz", dir=path.parent, delete=False) as f:
            staged = Path(f.name)
            np.savez_compressed(f, reference=reference, camera=inner, roi=roi,
                                version=1, site=site, **extra, **history)
        os.replace(staged, path)
    finally:
        if staged is not None:
            staged.unlink(missing_ok=True)
    if not ambient_only:
        print(f"Empty tray reference saved for this station ({site}).", flush=True)
        if site == "installed":
            print(f"Saved tray views: {1 + min(len(archive), MAX_SAVED_VIEWS - 1)} of {MAX_SAVED_VIEWS}.", flush=True)
    if source_jpeg is None and board and site == "installed":
        print("LED-off reference saved." if extra else "LED-off view was too dark or unstable to save.", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Calibrate the empty tray with the station stopped.")
    parser.add_argument("--config", required=True, type=Path)
    parser.add_argument("--roi", type=float, nargs=4, metavar=("LEFT", "TOP", "RIGHT", "BOTTOM"),
                        help="Fractional image bounds of the entire tray for confirmed, headless installs")
    parser.add_argument("--confirmed-empty", action="store_true")
    parser.add_argument("--ambient-only", action="store_true", help="Add an LED-off photo using the existing installed tray framing")
    parser.add_argument("--source-jpeg", type=Path, help="Exact operator-reviewed empty inner-camera JPEG for a desk test")
    parser.add_argument("--site", choices=("desk", "installed"), default="installed")
    args = parser.parse_args()
    if args.ambient_only and (args.source_jpeg is not None or args.roi is not None or args.site != "installed"):
        parser.error("--ambient-only uses the existing installed tray framing and the live inner camera")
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
        calibrate(config, args.roi, args.source_jpeg, args.site, board, ambient_only=args.ambient_only)
    except (ValueError, OSError, HardwareError, cv2.error) as exc:
        raise SystemExit(str(exc))
    finally:
        stop.set()
        if thread:
            thread.join(1.5)
