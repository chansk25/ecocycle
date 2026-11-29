"""Offline CLIP and a supervised Smart Bin transfer head. No QR data is input."""

import hashlib
import json
from pathlib import Path

import cv2
import numpy as np
import onnxruntime as ort


MODEL_DIR = Path(__file__).resolve().parent / "item_model"
VERSION = "bin_item_v2"
LABELS = ("computer_mouse", "phone_charger", "other")
SUPPORTED_LABELS = LABELS[:2]
VISION_SHA256 = "583fd1110a514667812fee7d684952aaf82a99b959760c8d7dca7e0ab9839299"
RGB_MEAN = np.array([0.48145466, 0.4578275, 0.40821073], np.float32)
RGB_STD = np.array([0.26862954, 0.26130258, 0.27577711], np.float32)


def checked(path, expected):
    with path.open("rb") as f:
        actual = hashlib.file_digest(f, "sha256").hexdigest()
    if actual != expected:
        raise ValueError(f"Invalid Smart Bin model checksum: {path.name}")


def make_session(path, threads=3):
    options = ort.SessionOptions()
    options.intra_op_num_threads = threads
    options.inter_op_num_threads = 1
    options.add_session_config_entry("session.intra_op.allow_spinning", "0")
    return ort.InferenceSession(
        str(path), sess_options=options, providers=["CPUExecutionProvider"]
    )


class ClipFeatures:
    def __init__(self, directory=MODEL_DIR, threads=3):
        path = Path(directory) / "vision_model_quantized.onnx"
        checked(path, VISION_SHA256)
        self.net = make_session(path, threads)
        self.output = next(
            o.name for o in self.net.get_outputs() if o.name == "image_embeds"
        )

    def extract(self, bgr):
        # Retain items at the edge of the tray. Replicated borders avoid a hard
        # black frame on the 4:3 webcam. No bounding boxes or QR are needed.
        h, w = bgr.shape[:2]
        scale = 224 / max(h, w)
        nw, nh = max(1, round(w * scale)), max(1, round(h * scale))
        small = cv2.resize(bgr, (nw, nh), interpolation=cv2.INTER_CUBIC)
        top, left = (224 - nh) // 2, (224 - nw) // 2
        small = cv2.copyMakeBorder(
            small, top, 224 - nh - top, left, 224 - nw - left, cv2.BORDER_REPLICATE
        )
        rgb = (small[:, :, ::-1].astype(np.float32) / 255 - RGB_MEAN) / RGB_STD
        pixels = np.ascontiguousarray(rgb.transpose(2, 0, 1)[None])
        vector = self.net.run([self.output], {"pixel_values": pixels})[0].ravel()
        return vector / max(1e-8, np.linalg.norm(vector))


def semantic_scores(features, texts, concept_labels):
    cosine = features @ texts.T
    return np.stack(
        [cosine[..., concept_labels == idx].max(axis=-1) for idx in range(3)], axis=-1
    )


def probabilities(scores):
    p = np.exp(scores - scores.max(axis=-1, keepdims=True))
    return p / p.sum(axis=-1, keepdims=True)


def supervised_scores(features, head):
    # A cable and a laptop supply occupy different parts of image embedding
    # space. Combine their independently learned logits only after prediction.
    fine = features @ head["weights"] + head["bias"]
    unknown = np.logaddexp.reduce(fine[..., 2:], axis=-1)
    return np.stack((fine[..., 0], fine[..., 1], unknown), axis=-1)


def neighbor_scores(features, head):
    """Average the closest distinct training families in CLIP space per label."""
    shape = features.shape[:-1]
    flat = features.reshape(-1, features.shape[-1])
    output = np.zeros((len(flat), 3), np.float32)
    # Chunk for offline evaluation; one station JPEG uses only one row.
    for i in range(0, len(flat), 128):
        similarities = flat[i : i + 128] @ head["prototypes"].T
        families = np.maximum.reduceat(similarities, head["group_offsets"], axis=1)
        for c in range(3):
            values = families[:, head["group_labels"] == c]
            k = min(3, values.shape[1])
            output[i : i + 128, c] = np.partition(values, -k, axis=1)[:, -k:].mean(
                axis=1
            )
    return output.reshape(*shape, 3)


def case_object_crop(image):
    """Return a crop around a dark object clear of the frame edges."""
    gray = cv2.cvtColor(image, cv2.COLOR_BGR2GRAY)
    height, width = gray.shape
    mask = (gray < min(88, np.median(gray) * .64)).astype(np.uint8)
    mask = cv2.morphologyEx(mask, cv2.MORPH_OPEN, np.ones((5, 5), np.uint8))
    mask = cv2.morphologyEx(mask, cv2.MORPH_CLOSE, np.ones((7, 7), np.uint8))
    contours, _ = cv2.findContours(mask, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
    candidates = []
    for contour in contours:
        area = cv2.contourArea(contour)
        x, y, w, h = cv2.boundingRect(contour)
        if (
            area >= width * height * .013
            and area >= w * h * .52
            and x > width * .07 and x + w < width * .93
            and y > height * .045 and y + h < height * .95
        ):
            candidates.append((area, x, y, w, h))
    if not candidates:
        return None
    _, x, y, w, h = max(candidates)
    margin = round(.12 * max(w, h))
    return image[
        max(0, y - margin):y + h + margin,
        max(0, x - margin):x + w + margin,
    ]


def charger_object_crop(image):
    """Keep a bright charger body and its nearby prongs in the same crop."""
    channel_max = image.max(axis=2)
    height, width = channel_max.shape
    limit = max(145, np.median(channel_max) * 1.30)
    mask = (channel_max > limit).astype(np.uint8)
    mask = cv2.morphologyEx(mask, cv2.MORPH_OPEN, np.ones((5, 5), np.uint8))
    mask = cv2.morphologyEx(mask, cv2.MORPH_CLOSE, np.ones((13, 13), np.uint8))
    contours, _ = cv2.findContours(mask, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
    candidates = []
    for contour in contours:
        area = cv2.contourArea(contour)
        x, y, w, h = cv2.boundingRect(contour)
        if not (
            width * height * .018 <= area <= width * height * .25
            and 0 < x < x + w < width and 0 < y < y + h < height
        ):
            continue
        if area < w * h * .55 or not .40 <= w / h <= 2.3:
            # A diagonal charger can fill its tilted outline even though much
            # of its horizontal crop is background. Keep the original pixels
            # for recognition, and use the tilted outline to check the shape.
            _, (body_width, body_height), angle = cv2.minAreaRect(contour)
            if not (
                12 <= angle % 90 <= 78
                and area >= body_width * body_height * .65
                and .40 <= body_width / body_height <= 2.3
            ):
                continue
        candidates.append((area, x, y, w, h))
    if not candidates:
        return None
    _, x, y, w, h = max(candidates)
    margin = round(.12 * max(w, h))
    return image[
        max(0, y - margin):y + h + margin,
        max(0, x - margin):x + w + margin,
    ]


class ItemRecognizer:
    def __init__(self, directory=MODEL_DIR, *, focus_item=None, inspect_tray=None):
        directory = Path(directory)
        m = json.loads((directory / "metadata.json").read_text(encoding="utf8"))
        if m["version"] != VERSION or tuple(m["labels"]) != LABELS:
            raise ValueError("Unsupported station recognition model")
        self.features = ClipFeatures(directory)
        path = directory / "classifier.npz"
        checked(path, m["classifier_sha256"])
        with np.load(path, allow_pickle=False) as data:
            self.head = {key: data[key] for key in data.files}
        self.metadata = m
        self.focus_item = focus_item
        self.inspect_tray = inspect_tray

    def predict_jpeg(self, photo_bytes):
        if (
            not isinstance(photo_bytes, bytes)
            or not photo_bytes.startswith(b"\xff\xd8\xff")
            or len(photo_bytes) > 256 * 1024
        ):
            raise ValueError("Invalid station JPEG")
        bgr = cv2.imdecode(np.frombuffer(photo_bytes, np.uint8), cv2.IMREAD_COLOR)
        if bgr is None:
            raise ValueError("Unreadable station JPEG")
        result = {"model_version": VERSION, "label": "unknown", "confidence": 0.0}
        if min(bgr.shape[:2]) < 64 or cv2.cvtColor(bgr, cv2.COLOR_BGR2GRAY).std() < 7:
            return result
        tray = self.inspect_tray(bgr) if self.inspect_tray is not None else 'uncertain'
        if tray == 'empty':
            return {**result, "label": "empty_tray"}
        if tray == 'occupied':
            result["label"] = "unverified_item"
        label, confidence, accepted = self._score(bgr)
        if label is None:
            return result
        if label == "unverified_item":
            return {**result, "label": label}
        if tray != 'occupied':
            result["confidence"] = confidence
        if accepted:
            result.update(label=label, confidence=confidence)
        elif label in SUPPORTED_LABELS and confidence >= 0.5 and self.focus_item is not None:
            focused = self.focus_item(bgr)
            if focused is not None:
                second_label, second_confidence, second_accepted = self._score(focused)
                if second_label == "unverified_item":
                    return {**result, "label": second_label, "confidence": 0.0}
                if second_accepted and second_label == label:
                    result.update(label=label, confidence=second_confidence)
        if (
            tray == "occupied"
            and label == "phone_charger"
            and result["label"] == "unverified_item"
        ):
            close_match = self._charger_crop_match(bgr)
            if close_match is not None:
                result.update(label=label, confidence=close_match)
        return result

    def _score(self, bgr, *, features=None):
        f = self.features.extract(bgr) if features is None else features
        h = self.head
        semantic = semantic_scores(f, h["texts"], h["concept_labels"])
        alpha = self.metadata["semantic_weight"]
        beta = self.metadata["neighbor_weight"]
        scores = (1 - alpha - beta) * supervised_scores(f, h) + alpha * 100 * semantic
        if beta:
            scores += beta * 45 * neighbor_scores(f, h)
        p = probabilities(scores)
        if not np.isfinite(p).all():
            return None, 0.0, False
        idx = int(p.argmax())
        label = LABELS[idx]
        if self._matches_earbud_case(bgr, f):
            return "unverified_item", 0.0, False
        accepted = (
            label in SUPPORTED_LABELS
            and p[idx] >= self.metadata["minimum_probability"][label]
            and semantic[idx] >= self.metadata["minimum_semantic"][label]
        )
        return label, float(p[idx]), accepted

    def _charger_crop_match(self, image):
        threshold = self.metadata.get("charger_crop_minimum_similarity")
        if threshold is None:
            return None
        crop = charger_object_crop(image)
        if crop is None:
            return None
        features = self.features.extract(crop)
        similarity = float((self.head["charger_crop_examples"] @ features).max())
        if similarity < threshold:
            return None
        # The cropped view must independently favor a charger. The reference
        # match supplies the operating score if the whole frame fell short.
        label, confidence, _ = self._score(crop, features=features)
        if label != "phone_charger" or confidence < 0.50:
            return None
        semantic = semantic_scores(
            features, self.head["texts"], self.head["concept_labels"]
        )[LABELS.index(label)]
        if semantic < self.metadata["minimum_semantic"][label]:
            return None
        return similarity

    def _matches_earbud_case(self, image, features):
        threshold = self.metadata.get("earbud_case_minimum_similarity")
        if threshold is None:
            return False
        examples = self.head["earbud_case_examples"]
        if (examples @ features).max() >= threshold:
            return True

        # The camera frame can put different amounts of rim and wall in the
        # picture. Give the learned case examples a second view with less rim.
        height, width = image.shape[:2]
        inset_y, inset_x = height // 32, width // 32
        inner = image[inset_y : height - inset_y, inset_x : width - inset_x]
        if (examples @ self.features.extract(inner)).max() >= threshold:
            return True

        crop_threshold = self.metadata.get("earbud_case_crop_minimum_similarity")
        if crop_threshold is None:
            return False
        foreground = case_object_crop(image)
        if foreground is None:
            return False
        crop_examples = self.head["earbud_case_crop_examples"]
        return (crop_examples @ self.features.extract(foreground)).max() >= crop_threshold
