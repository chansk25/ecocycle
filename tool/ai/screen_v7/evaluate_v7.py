"""Stage 2: the model the app ships today against the v7 candidate.

Both see the whole photo, as the app passes it. The current model is run
exactly as the app runs it: stretch to 224, quality gate, per-class
thresholds, glare veto, then the older crack detector as a phone fallback.
"""
import csv, json, sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageOps
import tensorflow as tf

ROOT = Path(__file__).parent
APP = Path('F:/StudioProjects1/ecocycle/assets/models')
rows = [r for r in csv.DictReader((ROOT / 'manifest.csv').open(encoding='utf-8')) if r['split'] == 'test']
old_rows = [
    r for r in csv.DictReader(
        (ROOT.parent / 'ecocycle_scratches_v6_20261126/dataset.csv').open(encoding='utf-8-sig')
    ) if r['split'] == 'holdout'
]


def interpreter(path):
    it = tf.lite.Interpreter(model_path=str(path), num_threads=4)
    it.allocate_tensors()
    return it


def run(it, array):
    i, o = it.get_input_details()[0], it.get_output_details()[0]
    it.set_tensor(i['index'], array[None].astype('float32'))
    it.invoke()
    return it.get_tensor(o['index'])[0]


def has_glare(a):
    """Port of hasScreenGlare in lib/src/services/screen_photo_quality.dart."""
    h, w, _ = a.shape
    mx, my, radius = w // 10, h // 10, 12
    s = a.astype(int)
    white235 = (s > 235).all(axis=2)
    white223 = (s > 223).all(axis=2)
    total = s.sum(axis=2)
    for y, x in zip(*np.nonzero(white235[my:h - my, mx:w - mx])):
        y, x = y + my, x + mx
        if white223[y - 2:y + 3, x - 2:x + 3].sum() < 12:
            continue
        halo = sum(
            345 < total[y + dy, x + dx] < 660
            for dy in (-6, 0, 6) for dx in (-6, 0, 6) if (dx, dy) != (0, 0)
        )
        if halo < 6:
            continue
        dark = sum(
            total[y + dy, x + dx] < 315
            for dy in range(-radius, radius + 1, 6) for dx in range(-radius, radius + 1, 6)
            if abs(dy) == radius or abs(dx) == radius
        )
        if dark >= 10:
            return True
    return False


surface = interpreter(APP / 'surface_phone.tflite')
surface_meta = json.loads((APP / 'surface_phone.json').read_text())
fallback = interpreter(APP / 'screen_damage.tflite')
fallback_meta = json.loads((APP / 'screen_damage_metadata.json').read_text())


def threshold_model(it, meta, a):
    p = run(it, a)
    best = int(np.argmax(p))
    label, score = meta['labels'][best], float(p[best])
    if label == 'not_screen' or score < meta['thresholds'].get(label, 1):
        return 'inconclusive', score
    if label in ('cracked', 'scratches') and has_glare(a):
        return 'inconclusive', None
    return label, score


def current_app(image):
    a = np.asarray(image.resize((224, 224), Image.Resampling.BILINEAR), 'float32')
    gray = a.mean(axis=2)
    if gray.var() < 100 or ((gray > 248) | (gray < 7)).mean() > .92:
        return 'inconclusive'
    label, score = threshold_model(surface, surface_meta, a)
    if label == 'inconclusive' and score is not None:
        second, _ = threshold_model(fallback, fallback_meta, a)
        if second == 'cracked':
            return 'cracked'
    return label


candidate = interpreter(sys.argv[1]) if len(sys.argv) > 1 else None
size = candidate.get_input_details()[0]['shape'][1] if candidate else 0


def new_scores(image):
    a = np.asarray(image.resize((size, size), Image.Resampling.BILINEAR), 'float32')
    return [float(v) for v in run(candidate, a)]


def open_image(path):
    with Image.open(path) as im:
        return ImageOps.exif_transpose(im).convert('RGB')


records = []
for r in rows:
    image = open_image(r['path'])
    records.append(dict(
        set='v7 test', source=r['source'], file=Path(r['path']).name,
        crack=int(r['crack']), display=int(r['display']), scratch=int(r['scratch']),
        current=current_app(image), new=new_scores(image) if candidate else None,
    ))
for r in old_rows:
    image = open_image(r['path'])
    records.append(dict(
        set='earlier holdout', source=r['source'], file=Path(r['path']).name,
        crack=int(r['label'] == 'cracked'), display=0,
        scratch=int(r['label'] == 'scratches'),
        clean=int(r['label'] == 'no_obvious_crack'), current=current_app(image),
        new=new_scores(image) if candidate else None,
    ))
out = Path(sys.argv[2]) if len(sys.argv) > 2 else ROOT / 'baseline_predictions.json'
out.write_text(json.dumps(records, indent=1))
print('wrote', out, len(records))
