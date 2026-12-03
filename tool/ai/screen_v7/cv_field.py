"""v10: add real phone-camera photos to training, with an honest check first.

The public training photos are soft 640 px exports. v7-v9 learned from them
and called clean screens "cracked" on the owner's sharp phone photos. This
script continues from the v9 weights with the owner's photos added.

1. Three-fold check: train with two thirds of the real photos, score the
   third that the model has not seen. Repeated so every real photo is scored
   exactly once by a model that never trained on it.
2. Final model: the same recipe with every real photo, saved to run_v10/.
"""
import csv, json, os
from pathlib import Path

os.environ.update(TF_CPP_MIN_LOG_LEVEL='2')
import numpy as np
from PIL import Image

ROOT = Path(__file__).parent
REPEAT = int(os.environ.get('REPEAT', 40))
EPOCHS = int(os.environ.get('EPOCHS', 2))
field = list(csv.DictReader((ROOT / 'field/labels.csv').open(encoding='utf-8')))
TARGET = {  # crack, display, scratch; -1 = unknown
    'clean': ('0', '0', '0'),
    'cracked': ('1', '0', '-1'),
    'scratches': ('0', '0', '1'),
}
# Stratified by hand so each fold holds out every kind of photo.
FOLD = {
    'owner_reflection_01.jpg': 0, 'owner_clean_05.jpg': 0, 'owner_clean_08.jpg': 0,
    'owner_reflection_02.jpg': 1, 'owner_clean_06.jpg': 1, 'owner_clean_09.jpg': 1,
    'owner_reflection_03.jpg': 2, 'owner_reflection_04.jpg': 2, 'owner_clean_07.jpg': 2,
    'web_cracked_01.jpg': 0, 'web_cracked_04.jpg': 0,
    'web_cracked_02.jpg': 1, 'web_cracked_05.jpg': 1,
    'web_cracked_03.jpg': 2,
    'web_scratches_01.jpg': 0, 'web_scratches_02.jpg': 1,
    'web_scratches_03.jpg': 2, 'web_scratches_04.jpg': 2,
}
assert set(FOLD) == {r['file'] for r in field}

source = (ROOT / 'train_v9.py').read_text(encoding='utf-8')
prefix = source[:source.index('history, best = [], -1.')]
anchor = "rows = list(csv.DictReader((ROOT / 'manifest.csv').open(encoding='utf-8')))\n"
assert prefix.count(anchor) == 1
prefix = prefix.replace(anchor, anchor + 'rows += EXTRA\n')


def prepared(path, size):
    with Image.open(path) as im:
        return np.asarray(im.convert('RGB').resize((size, size), Image.Resampling.BOX), 'float32')


test = [
    r for r in csv.DictReader((ROOT / 'manifest.csv').open(encoding='utf-8'))
    if r['split'] == 'test' and r['source'] == 'refined-mobile-tablet' and r['display'] == '0'
]
truth = np.array([int(r['crack']) for r in test])
test_pixels = None


def train(held_out):
    """Continue from v9 with every real photo outside `held_out` added."""
    global test_pixels
    extra = []
    for r in field:
        if FOLD[r['file']] == held_out:
            continue
        crack, display, scratch = TARGET[r['label']]
        extra += [dict(
            path=str(ROOT / 'field' / r['file']), source='field', split='train',
            group='field-' + r['file'], box='', crack=crack, display=display, scratch=scratch,
        )] * REPEAT
    scope = {'EXTRA': extra, '__file__': str(ROOT / 'train_v9.py'), '__name__': 'cv'}
    exec(compile(prefix, 'train_v9_prefix', 'exec'), scope)
    tf, model, base = scope['tf'], scope['model'], scope['base']
    # The prefix stops before train_v9.py loads its starting weights.
    model.load_weights(ROOT / 'run_v9' / 'best.keras')
    base.trainable = True
    for layer in base.layers:
        if isinstance(layer, tf.keras.layers.BatchNormalization):
            layer.trainable = False
    steps = (len(scope['train_y'])) // scope['BATCH']
    schedule = tf.keras.optimizers.schedules.CosineDecay(5e-5, steps * EPOCHS, alpha=.1)
    model.compile(optimizer=tf.keras.optimizers.Adam(schedule), loss=scope['masked_bce'])
    model.fit(scope['train_ds'], epochs=EPOCHS, verbose=0)
    size = scope['SIZE']
    if test_pixels is None:
        test_pixels = np.stack([prepared(r['path'], size) for r in test])
    public = model.predict(test_pixels, batch_size=24, verbose=0)[:, 0]
    real = model.predict(
        np.stack([prepared(ROOT / 'field' / r['file'], size) for r in field]), verbose=0
    )
    return model, public, real


def public_line(public):
    return ' | '.join(
        'limit %.2f: cracked %d/%d, clean flagged %d/%d' % (
            t, (public[truth == 1] >= t).sum(), (truth == 1).sum(),
            (public[truth == 0] >= t).sum(), (truth == 0).sum(),
        ) for t in (.5, .65)
    )


unseen = {}
for fold in (0, 1, 2):
    _, public, real = train(fold)
    print('fold %d  public test  %s' % (fold, public_line(public)), flush=True)
    for r, s in zip(field, real):
        if FOLD[r['file']] == fold:
            unseen[r['file']] = (r['label'], float(s[0]), float(s[2]))
            print('   unseen %-26s %-10s crack %.2f  scratch %.2f' % (r['file'], r['label'], s[0], s[2]), flush=True)
(ROOT / 'field' / 'cv_unseen_scores.json').write_text(json.dumps(unseen, indent=1))

model, public, real = train(None)
out = ROOT / 'run_v10'
out.mkdir(exist_ok=True)
model.save(out / 'best.keras')
print('final   public test  %s' % public_line(public), flush=True)
print('done', flush=True)
