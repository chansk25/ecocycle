"""Cache station CLIP embeddings for reviewed catalogue objects and other classes."""

import argparse
import hashlib
import sys
import zipfile
from pathlib import Path

import cv2
import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "smart_bin_station"))
from item_recognition import ClipFeatures


def seed_for(name):
    return int.from_bytes(hashlib.sha256(name.encode()).digest()[:8], "little")


def background(rng, size=224):
    base = rng.uniform(20, 215) + rng.uniform(-15, 15, (1, 1, 3))
    variation = cv2.resize(
        rng.normal(0, 6, (5, 5)).astype("float32"),
        (size, size),
        interpolation=cv2.INTER_CUBIC,
    )
    out = base + variation[:, :, None] + rng.normal(0, 2, (size, size, 1))
    out = np.clip(out, 0, 255).astype("uint8")
    for _ in range(rng.integers(1, 4)):
        shade = np.clip(base.ravel() + rng.uniform(-32, 32), 0, 255)
        cv2.line(
            out,
            tuple(rng.integers(-20, size + 20, 2)),
            tuple(rng.integers(-20, size + 20, 2)),
            shade.tolist(),
            int(rng.integers(1, 5)),
            cv2.LINE_AA,
        )
    return out


def overlay(image, target, rng, plain):
    h, w = image.shape[:2]
    if image.shape[2] == 4:
        # Remove empty catalogue margins before placing the object on the tray.
        alpha = image[:, :, 3]
        x, y, cw, ch = cv2.boundingRect((alpha > 32).astype("uint8"))
        if cw and ch:
            image = image[y : y + ch, x : x + cw]
    h, w = image.shape[:2]
    if image.shape[2] == 3:
        image = cv2.cvtColor(image, cv2.COLOR_BGR2BGRA)
    size = target.shape[0]
    scale = (0.88 if plain else rng.uniform(0.42, 0.91)) * size / max(h, w)
    # Resample the original only once down to working resolution.
    small = cv2.resize(
        image,
        (max(1, round(w * scale)), max(1, round(h * scale))),
        interpolation=cv2.INTER_AREA,
    )
    h, w = small.shape[:2]
    m = cv2.getRotationMatrix2D(
        (w / 2, h / 2), 0 if plain else rng.uniform(-180, 180), 1
    )
    offset = np.zeros(2) if plain else rng.uniform(-0.12, 0.12, 2) * size
    m[:, 2] += ((size - w) / 2, (size - h) / 2) + offset
    layer = cv2.warpAffine(small, m, (size, size))
    a = layer[:, :, 3:4].astype("float32") / 255
    obj = layer[:, :, :3].astype("float32")
    if not plain:
        obj = np.clip(obj * rng.uniform(0.60, 1.15) + rng.uniform(-8, 15), 0, 255)
    return np.clip(obj * a + target * (1 - a), 0, 255).astype("uint8")


def phash(bgr):
    gray = cv2.cvtColor(
        cv2.resize(bgr, (32, 32), interpolation=cv2.INTER_AREA), cv2.COLOR_BGR2GRAY
    )
    low = cv2.dct(gray.astype(np.float32))[:8, :8].ravel()
    return np.packbits(low > np.median(low[1:])).tobytes().hex()


def extract(zips, output, synthetic, clip_model):
    cv2.setNumThreads(2)
    encoder = ClipFeatures(clip_model)
    names, features, hashes, flips, shas = [], [], [], [], []
    for source in zips:
        with zipfile.ZipFile(source) as archive:
            for name in sorted(
                n for n in archive.namelist() if n.lower().endswith(".png")
            ):
                data = archive.read(name)
                image = cv2.imdecode(
                    np.frombuffer(data, np.uint8), cv2.IMREAD_UNCHANGED
                )
                if image is None:
                    raise ValueError(name)
                if image.ndim == 2:
                    image = cv2.cvtColor(image, cv2.COLOR_GRAY2BGR)
                if image.dtype != np.uint8:
                    raise ValueError(f"Unexpected pixel format for {name}")
                rng = np.random.default_rng(seed_for(name))
                views = []
                for i in range(4):
                    target = (
                        np.full((224, 224, 3), 245, np.uint8)
                        if i == 0
                        else background(rng)
                    )
                    composition = overlay(image, target, rng, i == 0)
                    if i == 0:
                        hashes.append(phash(composition))
                        flips.append(phash(cv2.flip(composition, 1)))
                    views.append(encoder.extract(composition))
                names.append(name)
                features.append(views)
                shas.append(hashlib.sha256(data).hexdigest())
                if len(names) % 100 == 0:
                    print(len(names), "originals encoded", flush=True)
    if synthetic:
        # Procedural nuisance cases supplement actual non-target photos. Track their metrics separately.
        for i in range(72):
            name = f"synthetic/empty_{i}.png"
            rng = np.random.default_rng(seed_for(name))
            views = []
            for _ in range(4):
                scene = background(rng)
                views.append(encoder.extract(scene))
            names.append(name)
            features.append(views)
            shas.append(name)
            hashes.append("")
            flips.append("")
    np.savez(
        output,
        names=np.array(names),
        features=np.stack(features),
        phash=hashes,
        fliphash=flips,
        sha=shas,
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    parser.add_argument("zips", nargs="+", type=Path)
    parser.add_argument("--add-empty", action="store_true")
    parser.add_argument("--clip-model", type=Path, required=True)
    args = parser.parse_args()
    extract(args.zips, args.output, args.add_empty, args.clip_model)
