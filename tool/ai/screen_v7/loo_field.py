"""Would real photos from the owner's phone fix the false alarm?

Leave-one-out over the field photos: briefly continue training from v9 with
all but one field photo added as clean examples, then score the one left out
and re-check the frozen test photos. Nothing here is a release candidate.
"""
import csv, json, os, sys
from pathlib import Path

os.environ.update(TF_CPP_MIN_LOG_LEVEL='2')
import numpy as np
from PIL import Image, ImageOps

ROOT = Path(__file__).parent
field = sorted((ROOT / 'field').glob('*.jpg'))
source = (ROOT / 'train_v9.py').read_text(encoding='utf-8')
prefix = source[:source.index('history, best = [], -1.')]
anchor = "rows = list(csv.DictReader((ROOT / 'manifest.csv').open(encoding='utf-8')))\n"
assert prefix.count(anchor) == 1
prefix = prefix.replace(anchor, anchor + 'rows += EXTRA\n')
REPEAT = int(os.environ.get('REPEAT', 150))
STEPS = int(os.environ.get('STEPS', 90))


def prepared(path, size):
    with Image.open(path) as im:
        im = ImageOps.exif_transpose(im).convert('RGB').resize((size, size), Image.Resampling.BOX)
    return np.asarray(im, 'float32')


test = [
    r for r in csv.DictReader((ROOT / 'manifest.csv').open(encoding='utf-8'))
    if r['split'] == 'test' and r['source'] == 'refined-mobile-tablet' and r['display'] == '0'
]
truth = np.array([int(r['crack']) for r in test])
limit = json.loads((ROOT / 'run_v9/screen_v7.json').read_text())['thresholds']['cracked']
test_pixels = None
folds = list(range(len(field)))[: int(os.environ.get('FOLDS', len(field)))]
for held in folds:
    extra = [
        dict(path=str(p), source='owner', split='train', group='owner', box='', crack='0', display='0', scratch='0')
        for k, p in enumerate(field) if k != held
    ] * REPEAT
    scope = {'EXTRA': extra, '__file__': str(ROOT / 'train_v9.py'), '__name__': 'loo'}
    exec(compile(prefix, 'train_v9_prefix', 'exec'), scope)
    tf, model, base = scope['tf'], scope['model'], scope['base']
    # The prefix stops before train_v9.py loads its starting weights.
    model.load_weights(ROOT / 'run_v9' / 'best.keras')
    base.trainable = True
    for layer in base.layers:
        if isinstance(layer, tf.keras.layers.BatchNormalization):
            layer.trainable = False
    model.compile(optimizer=tf.keras.optimizers.Adam(5e-5), loss=scope['masked_bce'])
    model.fit(scope['train_ds'].take(STEPS), epochs=1, verbose=0)
    size = scope['SIZE']
    if test_pixels is None:
        test_pixels = np.stack([prepared(r['path'], size) for r in test])
    scores = model.predict(test_pixels, batch_size=24, verbose=0)[:, 0]
    own = model.predict(np.stack([prepared(p, size) for p in field]), verbose=0)[:, 0]
    print(
        'left out %-26s -> its crack score %.3f %s | all four: %s | test cracked %d/%d, clean flagged %d/%d' % (
            field[held].name, own[held], 'FLAGGED' if own[held] >= limit else 'ok',
            ' '.join('%.2f' % v for v in own),
            int((scores[truth == 1] >= limit).sum()), int((truth == 1).sum()),
            int((scores[truth == 0] >= limit).sum()), int((truth == 0).sum()),
        ),
        flush=True,
    )
