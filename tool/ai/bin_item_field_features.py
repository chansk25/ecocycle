"""Encode labeled real scenes with their source groups and predefined splits."""

from pathlib import Path
import argparse
import base64
import csv
import hashlib
import sys

import cv2
import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "smart_bin_station"))
from item_recognition import ClipFeatures
from hardware import jpeg_base64
from bin_item_features import phash


def main(manifest, out, model):
    with manifest.open(encoding="utf-8-sig", newline="") as f:
        rows = list(csv.DictReader(f))
    model = ClipFeatures(model)
    features, names, labels, fine, groups, splits, hashes, shas = (
        [],
        [],
        [],
        [],
        [],
        [],
        [],
        [],
    )
    for row in rows:
        path = manifest.parent / row["path"]
        part = row["split"]
        if part not in ("train", "val", "validation"):
            raise ValueError("Only explicit training/validation photos belong here")
        data = path.read_bytes()
        frame = cv2.imdecode(np.frombuffer(data, np.uint8), cv2.IMREAD_COLOR)
        if frame is None:
            raise ValueError(path)
        # Keep originals for primary field evaluation. All transformations remain
        # with the same real source group and have no independent sample status.
        mirror = cv2.flip(frame, 1)
        bright = np.clip(frame.astype(np.float32) * 0.72 + 8, 0, 255).astype(np.uint8)
        h, w = frame.shape[:2]
        crop = frame[h // 12 : h - h // 12, w // 12 : w - w // 12]
        # Match the same bounded JPEG round-trip that the physical station uses.
        vectors = []
        for v in (frame, mirror, bright, crop):
            jpeg = base64.b64decode(jpeg_base64(v))
            deployed = cv2.imdecode(np.frombuffer(jpeg, np.uint8), cv2.IMREAD_COLOR)
            vectors.append(model.extract(deployed))
        features.append(vectors)
        names.append(f"{manifest.parent.name}/{path.name}")
        label = "other" if row["label"] == "unknown" else row["label"]
        if label not in ("computer_mouse", "phone_charger", "other"):
            raise ValueError(f"Unknown category {label}")
        labels.append(label)
        title = (row.get("title", "") + " " + row.get("source_member", "")).lower()
        fine.append(subcategory(label, title))
        groups.append(manifest.parent.name + "/" + row["group"])
        splits.append("train" if part == "train" else "validation")
        hashes.append(phash(frame))
        shas.append(hashlib.sha256(data).hexdigest())
    np.savez(
        out,
        names=names,
        features=np.array(features),
        labels=labels,
        fine=fine,
        groups=groups,
        splits=splits,
        phash=hashes,
        sha=shas,
        manifest_digest=hashlib.sha256(manifest.read_bytes()).hexdigest(),
    )
    print(out.name, len(rows), "labeled real originals")


def subcategory(label, title):
    if label != "other":
        return label
    for key, terms in {
        "nonphone_adapter": (
            "power supply",
            "netzte il",
            "netzteil",
            "laptop charger",
            "power adapter",
            "ac adapter",
            "barrel",
            "travel adapter",
            "travel adapt",
            "steckernetz",
            "usb hub",
        ),
        "cable": ("cable", "kabel", "usb cord", "cordset"),
        "phone": ("smartphone", "telephone", "mobile phone"),
        "keyboard": ("keyboard", "tastatur"),
        "headphones": ("headphone", "earphone", "earbud"),
        "laptop": ("laptop", "notebook computer"),
        "game_controller": ("controller", "gamepad"),
        "speaker": ("speaker", "lautsprecher"),
        "watch": ("smartwatch", "smart watch"),
        "monitor": ("monitor", "display screen"),
        "empty": ("empty tray", "empty table", "empty box"),
    }.items():
        if any(t in title for t in terms):
            return key
    return "misc"


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("manifest", type=Path)
    p.add_argument("output", type=Path)
    p.add_argument("clip_model", type=Path)
    args = p.parse_args()
    main(args.manifest, args.output, args.clip_model)
