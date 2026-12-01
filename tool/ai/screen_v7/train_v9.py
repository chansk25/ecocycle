"""v9: v8 plus sharpness augmentation, continued from the v8 weights.

The public training photos are soft 640 px exports, so v7/v8 learned that
crisp fine detail means a crack and flagged clean screens photographed with a
real phone camera. Here photos of every label are sharpened by a random
amount, so sharpness stops carrying any information about the label.

v8 notes: v7 plus reflection and fingerprint-haze augmentation.

A switched-off screen mirrors the photographer and shows smears; v7 read
those as cracks on a real phone. Here every training photo may receive a
mirrored scene and haze while keeping its label.

Original v7 notes: fine-tune MobileNetV2 on the v7 manifest.

Unlike v5/v6 (frozen ImageNet features + logistic regression at 224 px),
the network itself is trained, at 384 px, on device crops of varying
tightness so that it also copes with a whole photo.
Outputs three independent scores: cracked glass, display fault, scratches.
"""
import csv, json, os, time
from pathlib import Path

os.environ.update(TF_CPP_MIN_LOG_LEVEL='2')
import numpy as np
import tensorflow as tf

ROOT = Path(__file__).parent
SMOKE = os.environ.get('SMOKE') == '1'
SIZE, BATCH = 384, 24
OUT = ROOT / ('run_smoke' if SMOKE else 'run_v9')
OUT.mkdir(exist_ok=True)
tf.keras.utils.set_random_seed(20261201)

rows = list(csv.DictReader((ROOT / 'manifest.csv').open(encoding='utf-8')))


def part(split):
    r = [x for x in rows if x['split'] == split]
    if SMOKE:
        r = r[:: max(1, len(r) // 96)][:96]
    paths = [x['path'] for x in r]
    boxes = np.array(
        [list(map(float, x['box'].split())) if x['box'] else [.5, .5, 1., 1.] for x in r],
        'float32',
    )
    has_box = np.array([bool(x['box']) for x in r])
    y = np.array([[int(x['crack']), int(x['display']), int(x['scratch'])] for x in r], 'float32')
    return paths, boxes, has_box, y


def load(path):
    return tf.image.decode_jpeg(tf.io.read_file(path), channels=3)


def crop(img, box, margin_x, margin_y):
    shape = tf.cast(tf.shape(img)[:2], tf.float32)
    cx, cy, w, h = box[0], box[1], box[2], box[3]
    x0 = tf.clip_by_value(cx - w / 2 - margin_x[0] * w, 0., 1.)
    x1 = tf.clip_by_value(cx + w / 2 + margin_x[1] * w, 0., 1.)
    y0 = tf.clip_by_value(cy - h / 2 - margin_y[0] * h, 0., 1.)
    y1 = tf.clip_by_value(cy + h / 2 + margin_y[1] * h, 0., 1.)
    top = tf.cast(y0 * shape[0], tf.int32)
    left = tf.cast(x0 * shape[1], tf.int32)
    height = tf.maximum(tf.cast((y1 - y0) * shape[0], tf.int32), 16)
    width = tf.maximum(tf.cast((x1 - x0) * shape[1], tf.int32), 16)
    height = tf.minimum(height, tf.shape(img)[0] - top)
    width = tf.minimum(width, tf.shape(img)[1] - left)
    return tf.image.crop_to_bounding_box(img, top, left, height, width)


FULL = tf.constant([.5, .5, 1., 1.])


def mirror(img, scene):
    """Screen-blend another photo into part of the frame, as glossy glass does."""
    rh = tf.cast(tf.random.uniform([], .30, .85) * SIZE, tf.int32)
    rw = tf.cast(tf.random.uniform([], .30, .85) * SIZE, tf.int32)
    top = tf.random.uniform([], 0, SIZE - rh + 1, tf.int32)
    left = tf.random.uniform([], 0, SIZE - rw + 1, tf.int32)
    scene = tf.image.resize(scene, [rh, rw])
    scene = tf.image.pad_to_bounding_box(scene, top, left, SIZE, SIZE)
    strength = tf.random.uniform([], .15, .50)
    return 255. - (255. - img) * (255. - strength * scene) / 255.


def haze(img):
    """Fingerprint smear: soft, low-frequency brightening."""
    noise = tf.image.resize(tf.random.uniform([7, 5, 1]), [SIZE, SIZE], method='bicubic')
    return img + tf.square(tf.clip_by_value(noise, 0., 1.)) * tf.random.uniform([], 8., 45.)


def sharpen(img):
    """Unsharp mask of random radius and strength, as a sharp camera would give."""
    def soft(x, k):
        return tf.nn.avg_pool2d(x[None], ksize=k, strides=1, padding='SAME')[0]
    blur = tf.cond(tf.random.uniform([]) < .5, lambda: soft(img, 3), lambda: soft(soft(img, 3), 5))
    return img + tf.random.uniform([], .6, 3.6) * (img - blur)


def train_item(item, scene_path):
    path, box, has_box, y = item
    img = load(path)
    # A quarter of the time the device keeps the whole frame, as in a photo
    # the customer has framed themselves. Otherwise a looser or tighter crop,
    # uneven on each side, which also varies the aspect ratio.
    whole = tf.random.uniform([]) < .25
    mx = tf.random.uniform([2], .02, .55)
    my = tf.random.uniform([2], .02, .55)
    trim_x = -tf.random.uniform([2], 0., .12)
    trim_y = -tf.random.uniform([2], 0., .12)
    img = tf.cond(
        tf.logical_and(has_box, tf.logical_not(whole)),
        lambda: crop(img, box, mx, my),
        lambda: crop(img, FULL, trim_x, trim_y),
    )
    img = tf.image.resize(img, [SIZE, SIZE], antialias=True)
    img = tf.image.random_flip_left_right(img)
    img = tf.image.random_flip_up_down(img)
    img = tf.image.rot90(img, tf.random.uniform([], 0, 4, tf.int32))
    img = tf.image.random_brightness(img, 28.)
    img = tf.image.random_contrast(img, .75, 1.3)
    img = tf.image.random_saturation(img, .7, 1.3)
    # The mirrored scene is always a clean screen, so no crack is mirrored in.
    scene = tf.image.resize(load(scene_path), [SIZE, SIZE])
    scene = tf.image.rot90(scene, tf.random.uniform([], 0, 4, tf.int32))
    img = tf.cond(tf.random.uniform([]) < .5, lambda: mirror(img, scene), lambda: img)
    img = tf.cond(tf.random.uniform([]) < .4, lambda: haze(img), lambda: img)
    img = tf.cond(tf.random.uniform([]) < .65, lambda: sharpen(img), lambda: img)
    img = tf.clip_by_value(img, 0., 255.)
    img.set_shape([SIZE, SIZE, 3])
    return img, y


def eval_item(whole):
    def item(path, box, has_box, y):
        img = load(path)
        if not whole:
            m = tf.constant([.15, .15])
            img = tf.cond(has_box, lambda: crop(img, box, m, m), lambda: img)
        img = tf.image.resize(img, [SIZE, SIZE], antialias=True)
        img.set_shape([SIZE, SIZE, 3])
        return img, y
    return item


def dataset(split, fn, shuffle=False):
    paths, boxes, has_box, y = part(split)
    ds = tf.data.Dataset.from_tensor_slices((paths, boxes, has_box, y))
    if shuffle:
        ds = ds.shuffle(len(paths), reshuffle_each_iteration=True)
    ds = ds.map(fn, num_parallel_calls=tf.data.AUTOTUNE)
    return ds.batch(BATCH, drop_remainder=shuffle).prefetch(2), y


def training_set():
    paths, boxes, has_box, y = part('train')
    clean = [p for p, t in zip(paths, y) if t[0] == 0 and t[1] == 0]
    photos = tf.data.Dataset.from_tensor_slices((paths, boxes, has_box, y))
    photos = photos.shuffle(len(paths), reshuffle_each_iteration=True)
    scenes = tf.data.Dataset.from_tensor_slices(clean).shuffle(len(clean)).repeat()
    ds = tf.data.Dataset.zip((photos, scenes)).map(train_item, num_parallel_calls=tf.data.AUTOTUNE)
    return ds.batch(BATCH, drop_remainder=True).prefetch(2), y


train_ds, train_y = training_set()
val_crop, val_y = dataset('validation', eval_item(False))
val_whole, _ = dataset('validation', eval_item(True))

weights = ROOT.parents[1] / 'cache/keras/models/mobilenet_v2_weights_tf_dim_ordering_tf_kernels_0.5_224_no_top.h5'
base = tf.keras.applications.MobileNetV2(
    input_shape=(SIZE, SIZE, 3), alpha=.5, include_top=False, weights=None
)
base.load_weights(str(weights))
inputs = tf.keras.Input((SIZE, SIZE, 3))
x = tf.keras.layers.Rescaling(1 / 127.5, offset=-1.)(inputs)
x = base(x, training=False)  # batch-norm statistics stay as pretrained
# The average says what the screen looks like overall; the maximum keeps a
# single small defect from being averaged away.
x = tf.keras.layers.Concatenate()([
    tf.keras.layers.GlobalAveragePooling2D()(x),
    tf.keras.layers.GlobalMaxPooling2D()(x),
])
x = tf.keras.layers.Dropout(.3)(x)
outputs = tf.keras.layers.Dense(3, activation='sigmoid', name='scores')(x)
model = tf.keras.Model(inputs, outputs)

POS = tf.constant([1.0, 1.5, 3.0])


def masked_bce(y, p):
    known = tf.cast(y >= 0, tf.float32)
    y = tf.maximum(y, 0.)
    p = tf.clip_by_value(p, 1e-6, 1 - 1e-6)
    loss = -(POS * y * tf.math.log(p) + (1 - y) * tf.math.log(1 - p))
    return tf.reduce_sum(loss * known) / tf.maximum(tf.reduce_sum(known), 1.)


def auc(y, p):
    keep = y >= 0
    y, p = y[keep], p[keep]
    pos, neg = p[y == 1], p[y == 0]
    if not len(pos) or not len(neg):
        return float('nan')
    order = np.argsort(np.concatenate([pos, neg]), kind='mergesort')
    ranks = np.empty(len(order))
    ranks[order] = np.arange(1, len(order) + 1)
    return float((ranks[:len(pos)].sum() - len(pos) * (len(pos) + 1) / 2) / (len(pos) * len(neg)))


history, best = [], -1.


def epoch_end(stage, epoch, started):
    global best
    pc = model.predict(val_crop, verbose=0)
    pw = model.predict(val_whole, verbose=0)
    row = dict(stage=stage, epoch=epoch, minutes=round((time.time() - started) / 60, 1))
    for j, name in enumerate(['crack', 'display', 'scratch']):
        row[name + '_auc_crop'] = round(auc(val_y[:, j], pc[:, j]), 4)
        row[name + '_auc_whole'] = round(auc(val_y[:, j], pw[:, j]), 4)
    # The app shows whole photos, and cracks are the question that matters.
    score = (
        .5 * row['crack_auc_whole'] + .2 * row['crack_auc_crop']
        + .15 * row['display_auc_whole'] + .15 * row['scratch_auc_whole']
    )
    row['score'] = round(score, 4)
    history.append(row)
    print(json.dumps(row), flush=True)
    if score > best:
        best = score
        model.save(OUT / 'best.keras')
    (OUT / 'history.json').write_text(json.dumps(history, indent=1))


started = time.time()
steps = len(train_y) // BATCH


def run(stage, epochs, schedule):
    model.compile(optimizer=tf.keras.optimizers.Adam(schedule), loss=masked_bce)
    for e in range(epochs):
        model.fit(train_ds, epochs=1, verbose=2 if SMOKE else 0)
        epoch_end(stage, e + 1, started)


# Continue from v8 rather than from ImageNet: only the new augmentation changes.
model.load_weights(ROOT / 'run_v8' / 'best.keras')

base.trainable = True
for layer in base.layers:
    if isinstance(layer, tf.keras.layers.BatchNormalization):
        layer.trainable = False
tune_epochs = 1 if SMOKE else int(os.environ.get('EPOCHS', 6))
run(
    'finetune',
    tune_epochs,
    tf.keras.optimizers.schedules.CosineDecay(1e-4, steps * tune_epochs, alpha=.05),
)
model.save(OUT / 'last.keras')
print('done', round((time.time() - started) / 60, 1), 'min; best score', round(best, 4), flush=True)
