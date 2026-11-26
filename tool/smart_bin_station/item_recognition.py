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


class ItemRecognizer:
    def __init__(self, directory=MODEL_DIR, *, focus_item=None):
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
        idx, confidence, accepted = self._score(bgr)
        if idx is None:
            return result
        label = LABELS[idx]
        result["confidence"] = confidence
        if accepted:
            result["label"] = label
        elif idx < 2 and confidence >= 0.5 and self.focus_item is not None:
            focused = self.focus_item(bgr)
            if focused is not None:
                second_idx, second_confidence, second_accepted = self._score(focused)
                if second_accepted and second_idx == idx:
                    result.update(label=label, confidence=second_confidence)
        return result

    def _score(self, bgr):
        f = self.features.extract(bgr)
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
        accepted = (
            idx < 2
            and p[idx] >= self.metadata["minimum_probability"][label]
            and semantic[idx] >= self.metadata["minimum_semantic"][label]
        )
        return idx, float(p[idx]), accepted
