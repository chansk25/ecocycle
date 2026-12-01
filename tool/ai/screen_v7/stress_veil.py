"""Second reflection stress test, modelled on real switched-off screens.

The owner's photos show what the first test missed: the dark glass carries a
grey veil of reflected ceiling light, broken up by streaky finger smears,
with the photographer's phone and hand cut out of it as sharp dark shapes,
plus a few dust specks. This lays that over test photos with known labels.

    python stress_veil.py <model.tflite> <metadata.json> [sheet.jpg]
"""
import csv, json, sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageOps
import tensorflow as tf

ROOT = Path(__file__).parent
meta = json.loads(Path(sys.argv[2]).read_text())
limit = meta['thresholds']['cracked']
it = tf.lite.Interpreter(model_path=sys.argv[1], num_threads=4)
it.allocate_tensors()
i, o = it.get_input_details()[0], it.get_output_details()[0]
size = int(i['shape'][1])


def score(image):
    a = np.asarray(image.convert('RGB').resize((size, size), Image.Resampling.BOX), 'float32')
    it.set_tensor(i['index'], a[None])
    it.invoke()
    return float(it.get_tensor(o['index'])[0][0])


def veil(image, box, rng):
    w, h = image.size
    cx, cy, bw, bh = box
    x0, y0 = int((cx - bw * .44) * w), int((cy - bh * .44) * h)
    x1, y1 = int((cx + bw * .44) * w), int((cy + bh * .44) * h)
    gw, gh = x1 - x0, y1 - y0
    # Streaky smears: noise stretched along one direction, then turned.
    streak = Image.fromarray((rng.random((40, 4)) * 255).astype('uint8')).resize(
        (gw * 2, gh * 2), Image.Resampling.BICUBIC
    ).rotate(rng.uniform(0, 180), resample=Image.Resampling.BILINEAR)
    streak = streak.crop((gw // 2, gh // 2, gw // 2 + gw, gh // 2 + gh))
    cloud = Image.fromarray((rng.random((5, 4)) * 255).astype('uint8')).resize((gw, gh), Image.Resampling.BICUBIC)
    light = (.35 + .65 * np.asarray(cloud, 'float32') / 255) * (.55 + .45 * np.asarray(streak, 'float32') / 255)
    # The photographer's phone and hand block the light: sharp dark shapes.
    shade = Image.new('L', (gw, gh), 255)
    d = ImageDraw.Draw(shade)
    pw, ph = int(gw * rng.uniform(.35, .6)), int(gh * rng.uniform(.25, .45))
    px, py = rng.integers(0, gw - pw), rng.integers(gh // 4, gh - ph)
    d.rounded_rectangle([px, py, px + pw, py + ph], radius=int(pw * .12), fill=int(rng.uniform(0, 60)))
    ex, ey = px + pw * rng.uniform(.2, .8), py + ph * rng.uniform(.6, 1.1)
    d.ellipse([ex - pw * .5, ey - ph * .3, ex + pw * .5, ey + ph * .6], fill=int(rng.uniform(0, 50)))
    shade = np.asarray(shade.filter(ImageFilter.GaussianBlur(rng.uniform(.6, 1.6))), 'float32') / 255
    add = light * shade * rng.uniform(35, 110)
    # Dust.
    specks = (rng.random((gh, gw)) > .9996).astype('float32')
    specks = np.asarray(Image.fromarray((specks * 255).astype('uint8')).filter(ImageFilter.MaxFilter(3)), 'float32')
    add += specks * rng.uniform(.3, .8)
    base = np.asarray(image, 'float32').copy()
    base[y0:y1, x0:x1] += add[..., None]
    return Image.fromarray(np.clip(base, 0, 255).astype('uint8'))


rows = [
    r for r in csv.DictReader((ROOT / 'manifest.csv').open(encoding='utf-8'))
    if r['source'] == 'refined-mobile-tablet' and r['split'] == 'test' and r['display'] == '0'
]
rng = np.random.default_rng(7)
plain = {'clean': [0, 0], 'cracked': [0, 0]}
veiled = {'clean': [0, 0], 'cracked': [0, 0]}
samples = []
for r in rows:
    kind = 'cracked' if r['crack'] == '1' else 'clean'
    image = Image.open(r['path']).convert('RGB')
    box = tuple(map(float, r['box'].split()))
    plain[kind][0] += score(image) >= limit; plain[kind][1] += 1
    for _ in range(3):
        v = veil(image, box, rng)
        s = score(v)
        veiled[kind][0] += s >= limit; veiled[kind][1] += 1
        if kind == 'clean' and len(samples) < 12:
            samples.append((v, s))

print(meta['model_version'], 'crack limit', limit)
print('as photographed  : cracked flagged %d/%d   clean flagged %d/%d' % (*plain['cracked'], *plain['clean']))
print('with veil + shade: cracked flagged %d/%d   clean flagged %d/%d' % (*veiled['cracked'], *veiled['clean']))
for path in sorted((ROOT / 'field').glob('*.jpg')):
    image = ImageOps.exif_transpose(Image.open(path)).convert('RGB')
    print('field photo %-28s crack score %.3f %s' % (path.name, score(image), 'FLAGGED' if score(image) >= limit else 'ok'))
if len(sys.argv) > 3:
    sheet = Image.new('RGB', (220 * 6, 220 * 2), 'white')
    for n, (v, s) in enumerate(samples):
        t = v.resize((216, 216))
        ImageDraw.Draw(t).text((4, 4), '%.2f' % s, fill='yellow', stroke_width=2, stroke_fill='black')
        sheet.paste(t, ((n % 6) * 220 + 2, (n // 6) * 220 + 2))
    sheet.save(sys.argv[3], quality=88)
