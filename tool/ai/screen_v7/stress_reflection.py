"""Reflection stress test for a screen model.

A switched-off screen mirrors the photographer's phone and hand, and shows
fingerprints. This script lays that kind of reflection and haze over test
photos with known labels and counts how the model's crack calls change:
clean screens must stay clean, cracked ones must stay cracked.

    python stress_reflection.py <model.tflite> <metadata.json>
"""
import csv, json, sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageFilter, ImageOps
import tensorflow as tf

ROOT = Path(__file__).parent
model, meta = sys.argv[1], json.loads(Path(sys.argv[2]).read_text())
limit = meta['thresholds']['cracked']
it = tf.lite.Interpreter(model_path=model, num_threads=4)
it.allocate_tensors()
i, o = it.get_input_details()[0], it.get_output_details()[0]
size = int(i['shape'][1])


def score(image):
    a = np.asarray(image.convert('RGB').resize((size, size), Image.Resampling.BOX), 'float32')
    it.set_tensor(i['index'], a[None])
    it.invoke()
    return float(it.get_tensor(o['index'])[0][0])


def mirror(image, box, source, rng):
    """Screen-blend `source` into the device area, as glossy glass would."""
    w, h = image.size
    cx, cy, bw, bh = box
    x0, y0 = int((cx - bw * .42) * w), int((cy - bh * .42) * h)
    x1, y1 = int((cx + bw * .42) * w), int((cy + bh * .42) * h)
    base = np.asarray(image, 'float32').copy()
    area = base[y0:y1, x0:x1]
    # The mirrored scene fills part of the glass, with its own hard outline.
    rh = int((y1 - y0) * rng.uniform(.35, .8)); rw = int((x1 - x0) * rng.uniform(.5, .95))
    ry = rng.integers(0, (y1 - y0) - rh + 1); rx = rng.integers(0, (x1 - x0) - rw + 1)
    scene = np.asarray(source.resize((rw, rh), Image.Resampling.BILINEAR), 'float32')
    strength = rng.uniform(.18, .45)
    patch = area[ry:ry + rh, rx:rx + rw]
    area[ry:ry + rh, rx:rx + rw] = 255 - (255 - patch) * (255 - strength * scene) / 255
    # Fingerprint haze: soft, low-frequency brightening.
    haze = Image.fromarray((rng.random((7, 5)) * 255).astype('uint8')).resize(
        (x1 - x0, y1 - y0), Image.Resampling.BICUBIC
    ).filter(ImageFilter.GaussianBlur(6))
    area += (np.asarray(haze, 'float32')[..., None] / 255) ** 2 * rng.uniform(10, 45)
    base[y0:y1, x0:x1] = area
    return Image.fromarray(np.clip(base, 0, 255).astype('uint8'))


rows = [
    r for r in csv.DictReader((ROOT / 'manifest.csv').open(encoding='utf-8'))
    if r['source'] == 'refined-mobile-tablet' and r['split'] in ('test', 'validation')
]
test = [r for r in rows if r['split'] == 'test' and r['display'] == '0']
# Scenes to mirror: clean validation photos, so no crack is ever mirrored in.
scenes = [r for r in rows if r['split'] == 'validation' and r['crack'] == '0' and r['display'] == '0']
rng = np.random.default_rng(20261201)
plain = {'clean': [0, 0], 'cracked': [0, 0]}
mirrored = {'clean': [0, 0], 'cracked': [0, 0]}
for r in test:
    kind = 'cracked' if r['crack'] == '1' else 'clean'
    image = Image.open(r['path']).convert('RGB')
    box = tuple(map(float, r['box'].split()))
    plain[kind][0] += score(image) >= limit; plain[kind][1] += 1
    for _ in range(3):
        scene = Image.open(scenes[rng.integers(len(scenes))]['path']).convert('RGB')
        mirrored[kind][0] += score(mirror(image, box, scene, rng)) >= limit; mirrored[kind][1] += 1

print(meta['model_version'], 'crack limit', limit)
print('as photographed : cracked flagged %d/%d   clean flagged %d/%d' % (*plain['cracked'], *plain['clean']))
print('with reflection : cracked flagged %d/%d   clean flagged %d/%d' % (*mirrored['cracked'], *mirrored['clean']))
for path in sorted((ROOT / 'field').glob('*.jpg')):
    image = ImageOps.exif_transpose(Image.open(path)).convert('RGB')
    print('field photo %-28s crack score %.3f' % (path.name, score(image)))
