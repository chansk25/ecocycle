"""Stage 2: export the best checkpoint to TFLite and fix its thresholds.

Thresholds come from the validation split only. Each is the lowest score at
which no more than the stated share of unaffected validation photos would be
flagged, so a positive result is rarely a false alarm.
"""
import csv, hashlib, json, sys
from pathlib import Path

import numpy as np
from PIL import Image
import tensorflow as tf

ROOT = Path(__file__).parent
RUN = ROOT / (sys.argv[1] if len(sys.argv) > 1 else 'run_v7')
NAMES = ['cracked', 'display_fault', 'scratches']
FALSE_ALARM = {'cracked': .05, 'display_fault': .05, 'scratches': .05}


def masked_bce(y, p):  # only needed to load the checkpoint
    return tf.reduce_mean(p)


model = tf.keras.models.load_model(RUN / 'best.keras', custom_objects={'masked_bce': masked_bce})
size = model.input_shape[1]


@tf.function(input_signature=[tf.TensorSpec((1, size, size, 3), tf.float32)])
def infer(rgb):
    return model(rgb, training=False)


# Freeze the weights into the graph first; converting the live Keras model
# directly dropped them.
from tensorflow.python.framework.convert_to_constants import convert_variables_to_constants_v2

frozen = convert_variables_to_constants_v2(infer.get_concrete_function())
buffer = tf.lite.TFLiteConverter.from_concrete_functions([frozen]).convert()
assert len(buffer) > 1_000_000, 'converted model is missing its weights'
(RUN / 'screen_v7.tflite').write_bytes(buffer)

it = tf.lite.Interpreter(model_content=buffer, num_threads=4)
it.allocate_tensors()
i, o = it.get_input_details()[0], it.get_output_details()[0]


def score(path):
    with Image.open(path) as im:
        a = np.asarray(im.convert('RGB').resize((size, size), Image.Resampling.BILINEAR), 'float32')
    it.set_tensor(i['index'], a[None])
    it.invoke()
    return it.get_tensor(o['index'])[0].copy(), a


val = [r for r in csv.DictReader((ROOT / 'manifest.csv').open(encoding='utf-8')) if r['split'] == 'validation']
scores, worst = [], 0.
for n, r in enumerate(val):
    s, a = score(r['path'])
    scores.append(s)
    if n < 40:  # the converted model must agree with the trained one
        worst = max(worst, float(np.abs(model(a[None], training=False).numpy()[0] - s).max()))
scores = np.array(scores)
assert np.isfinite(scores).all() and worst < 1e-3, ('converted model disagrees', worst)
truth = np.array([[int(r['crack']), int(r['display']), int(r['scratch'])] for r in val])

thresholds, validation = {}, {}
for j, name in enumerate(NAMES):
    known = truth[:, j] >= 0
    neg = np.sort(scores[known & (truth[:, j] == 0), j])
    pos = scores[known & (truth[:, j] == 1), j]
    t = float(neg[int(np.ceil(len(neg) * (1 - FALSE_ALARM[name]))) - 1]) + 1e-6
    t = min(max(t, .5), .98)
    thresholds[name] = round(t, 4)
    validation[name] = dict(
        positives=int(len(pos)), negatives=int(len(neg)),
        caught=int((pos >= t).sum()), false_alarms=int((neg >= t).sum()),
    )

meta = dict(
    model_version='screen_v7_mnv2_05_384_20261201',
    model_sha256=hashlib.sha256(buffer).hexdigest(),
    input=dict(shape=[1, size, size, 3], range=[0, 255], resize='stretch bilinear'),
    outputs=NAMES, output_kind='independent sigmoid scores',
    thresholds=thresholds, validation_at_thresholds=validation,
    tflite_max_abs_error=round(worst, 6),
)
(RUN / 'screen_v7.json').write_text(json.dumps(meta, indent=2))
print(json.dumps(meta, indent=2))
print('bytes', len(buffer))
