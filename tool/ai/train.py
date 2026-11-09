"""Train MobileNetV2, optionally fine-tune upper blocks, and export a CPU model.

This command never reads holdout image pixels or holdout predictions.
"""
import argparse
import os
import platform
import shutil
import subprocess
import sys
import time
import hashlib
from pathlib import Path

sys.dont_write_bytecode = True
from ai_common import (ROOT, choose_thresholds, external, load_rgb, metrics,
                       prediction_rows, quality_reason, read_json, save_csv,
                       save_json, sha256, utcnow, verify_dataset, version_name)


def tensorflow(seed, threads):
    # Set before importing TensorFlow/Keras; all caches and temporary files external.
    for key, value in {'CUDA_VISIBLE_DEVICES': '-1', 'TF_DETERMINISTIC_OPS': '1',
                       'TF_ENABLE_ONEDNN_OPTS': '0', 'TF_CPP_MIN_LOG_LEVEL': '2',
                       'KERAS_HOME': str(ROOT / 'cache' / 'keras'),
                       'TMP': str(ROOT / 'cache' / 'tmp'), 'TEMP': str(ROOT / 'cache' / 'tmp')}.items():
        os.environ[key] = value
    (ROOT / 'cache' / 'tmp').mkdir(parents=True, exist_ok=True)
    import tensorflow as tf
    if tf.__version__ != '2.20.0':
        raise RuntimeError(f'TensorFlow 2.20.0 required; found {tf.__version__}')
    tf.config.set_visible_devices([], 'GPU')
    tf.config.threading.set_inter_op_parallelism_threads(1)
    tf.config.threading.set_intra_op_parallelism_threads(threads)
    tf.keras.utils.set_random_seed(seed)
    tf.config.experimental.enable_op_determinism()
    return tf


def augment(rgb, rng):
    import numpy as np
    from PIL import Image, ImageEnhance, ImageOps
    im = Image.fromarray(rgb.astype('uint8'))
    if rng.random() < 0.5:
        im = ImageOps.mirror(im)
    im = ImageEnhance.Brightness(im).enhance(float(rng.uniform(0.85, 1.15)))
    im = ImageEnhance.Contrast(im).enhance(float(rng.uniform(0.9, 1.1)))
    # No crops or border removal: all screen pixels remain represented.
    return np.asarray(im, dtype=np.float32)


def features(extractor, rows, labels, views, batch_size, rng):
    import numpy as np
    xs, ys, reasons = [], [], []
    for row in rows:
        rgb = load_rgb(row)
        reasons.append(quality_reason(row, rgb))
        for view in range(views):
            xs.append(rgb if view == 0 else augment(rgb, rng))
            ys.append(labels.index(row['label']))
    x = np.stack(xs)
    f = np.concatenate([extractor(x[i:i+batch_size], training=False).numpy()
                        for i in range(0, len(x), batch_size)])
    return f, np.asarray(ys, dtype=np.int64), reasons, x


def lite_predict(tf, model_path, images, labels):
    import numpy as np
    interpreter = tf.lite.Interpreter(model_path=str(model_path), num_threads=2)
    interpreter.allocate_tensors()
    inputs, outputs = interpreter.get_input_details(), interpreter.get_output_details()
    if len(inputs) != 1 or len(outputs) != 1:
        raise ValueError('Expected exactly one input/output tensor')
    inp, out = inputs[0], outputs[0]
    if list(inp['shape']) != [1, 224, 224, 3] or inp['dtype'] != np.float32:
        raise ValueError(f'Wrong input contract: {inp}')
    if list(out['shape']) != [1, len(labels)] or out['dtype'] != np.float32:
        raise ValueError(f'Wrong output contract: {out}')
    result = []
    for rgb in images:
        interpreter.set_tensor(inp['index'], rgb[None].astype(np.float32))
        interpreter.invoke()
        result.append(interpreter.get_tensor(out['index'])[0].copy())
    return np.stack(result)


def weight_digest(values):
    digest = hashlib.sha256()
    for value in values:
        digest.update(str(value.shape).encode())
        digest.update(value.tobytes())
    return digest.hexdigest()


def finetune(tf, extractor, base, head, xt, yt, xv, yv, weights, args, rng, deadline, result_dir, warmup_loss, warmup_epoch):
    """Actually update upper convolution kernels; freeze all BN state/parameters."""
    import numpy as np
    base.trainable = True
    start_name = f'block_{args.finetune_from_block}_expand'
    names = [layer.name for layer in base.layers]
    if start_name not in names:
        raise ValueError(f'MobileNetV2 block not found: {start_name}')
    start_index = names.index(start_name)
    for index, layer in enumerate(base.layers):
        layer.trainable = index >= start_index and not isinstance(layer, tf.keras.layers.BatchNormalization)
    frozen_layers = [layer for layer in base.layers if not layer.trainable and layer.weights]
    frozen_before = {layer.name: weight_digest(layer.get_weights()) for layer in frozen_layers}
    trainable_before = {layer.name: [v.copy() for v in layer.get_weights()] for layer in base.layers if layer.trainable and layer.weights}
    # extractor calls base(training=False): BN stays in inference mode even
    # while gradients reach trainable convolutions. Head dropout trains normally.
    inputs = tf.keras.Input(shape=(224, 224, 3), dtype=tf.float32)
    model = tf.keras.Model(inputs, head(extractor(inputs)), name='fine_tuning_model')
    model.compile(optimizer=tf.keras.optimizers.Adam(args.finetune_learning_rate, clipnorm=1.0),
                  loss='sparse_categorical_crossentropy')
    best_loss, best_weights = warmup_loss, model.get_weights()
    best_epoch, stale, records, batches = 0, 0, [], 0
    started = time.monotonic()
    for epoch in range(args.finetune_epochs):
        if time.monotonic() >= deadline:
            break
        order = rng.permutation(len(xt))
        model.reset_metrics()
        completed_batches = 0
        for start in range(0, len(order), args.batch_size):
            if time.monotonic() >= deadline:
                break
            indices = order[start:start+args.batch_size]
            model.train_on_batch(xt[indices], yt[indices], sample_weight=weights[indices])
            batches += 1
            completed_batches += 1
        if not completed_batches:
            break
        probabilities = np.concatenate([model(xv[i:i+args.batch_size], training=False).numpy()
                                         for i in range(0, len(xv), args.batch_size)])
        if not np.isfinite(probabilities).all():
            raise ValueError('Non-finite fine-tune validation predictions')
        loss = float(-np.log(np.clip(probabilities[np.arange(len(yv)), yv], 1e-7, 1)).mean())
        records.append({'stage': 'fine_tune', 'epoch': epoch+1, 'validation_cross_entropy': loss,
                        'validation_accuracy': float((probabilities.argmax(1) == yv).mean()),
                        'batches_completed': completed_batches, 'elapsed_seconds': time.monotonic()-started})
        print(f'Fine-tune {epoch+1}: validation_cross_entropy={loss:.6f}, batches={completed_batches}', flush=True)
        save_csv(result_dir / 'fine_tune_history.csv', records)
        if loss < best_loss - args.min_delta:
            best_loss, best_weights, best_epoch, stale = loss, model.get_weights(), epoch+1, 0
        else:
            stale += 1
        if stale >= args.finetune_patience:
            break
    # Prove this was actual fine-tuning even if validation keeps warmup weights.
    attempted_delta = max([float(np.max(np.abs(after-before)))
                           for layer in base.layers if layer.name in trainable_before
                           for before, after in zip(trainable_before[layer.name], layer.get_weights())] or [0.])
    frozen_after = {layer.name: weight_digest(layer.get_weights()) for layer in frozen_layers}
    if frozen_before != frozen_after:
        raise ValueError('Frozen lower-layer or batch-normalization weights changed')
    if batches and attempted_delta == 0:
        raise ValueError('Fine-tune ran but upper convolution weights did not change')
    model.set_weights(best_weights)
    selected_delta = max([float(np.max(np.abs(after-before)))
                          for layer in base.layers if layer.name in trainable_before
                          for before, after in zip(trainable_before[layer.name], layer.get_weights())] or [0.])
    evidence = {'enabled': True, 'first_trainable_block': args.finetune_from_block,
                'learning_rate': args.finetune_learning_rate, 'bn_training_mode': False,
                'all_batch_normalization_frozen': True, 'frozen_weight_hashes_before': frozen_before,
                'frozen_weight_hashes_after': frozen_after, 'frozen_weights_unchanged': True,
                'trainable_base_layers': list(trainable_before), 'training_batches': batches,
                'attempted_base_max_absolute_weight_change': attempted_delta,
                'selected_base_max_absolute_weight_change': selected_delta,
                'warmup_validation_loss': warmup_loss, 'selected_validation_loss': best_loss,
                'selected_stage': 'fine_tune' if best_epoch else 'head_warmup',
                'selected_stage_epoch': best_epoch if best_epoch else warmup_epoch, 'time_limit_reached': time.monotonic() >= deadline,
                'elapsed_seconds': time.monotonic()-started,
                'selection_rule': 'Lowest validation cross-entropy across warmup and fine-tune; no holdout access'}
    save_json(result_dir / 'fine_tune_audit.json', evidence)
    return evidence


def train(args):
    import numpy as np
    dataset = external(args.dataset)
    audit, rows = verify_dataset(dataset)
    version = version_name(args.model_version)
    result_dir, model_dir = ROOT / 'results' / version, ROOT / 'models' / version
    if result_dir.exists() or model_dir.exists():
        raise ValueError('Use a new version; existing experiments are immutable')
    result_dir.mkdir(parents=True)
    model_dir.mkdir(parents=True)
    save_json(result_dir / 'status.json', {'status': 'training', 'started_at_utc': utcnow()})
    config = dict(vars(args), dataset=str(dataset), dataset_audit_sha256=sha256(dataset / 'dataset.json'))
    save_json(result_dir / 'config.json', config)
    code_dir = result_dir / 'code'
    code_dir.mkdir()
    for script in Path(__file__).parent.glob('*.py'):
        shutil.copy2(script, code_dir / script.name)
    save_json(result_dir / 'code_sha256.json', {p.name: sha256(p) for p in code_dir.iterdir()})
    for filename in ('manifest.csv', 'splits.csv', 'provenance.json', 'dataset.json'):
        shutil.copy2(dataset / filename, result_dir / filename)
    tf = tensorflow(args.seed, args.threads)
    freeze = subprocess.check_output([sys.executable, '-m', 'pip', 'freeze'], text=True)
    (result_dir / 'environment.lock.txt').write_text(freeze, encoding='utf-8')
    save_json(result_dir / 'environment.json', {'python': sys.version, 'platform': platform.platform(),
               'tensorflow': tf.__version__, 'keras': tf.keras.__version__, 'numpy': np.__version__,
               'cpu_only': True, 'threads': args.threads, 'deterministic_ops': True,
               'reproduction_scope': 'Same code/data/dependencies/hardware. Cross-platform bitwise identity is not promised.'})
    labels = audit['labels']
    tr = [r for r in rows if r['split'] == 'train']
    va = [r for r in rows if r['split'] == 'validation']
    inputs = tf.keras.Input(shape=(224, 224, 3), dtype=tf.float32, name='rgb_0_255')
    scaled = tf.keras.layers.Rescaling(1.0 / 127.5, offset=-1.0, name='mobilenet_preprocessing')(inputs)
    base = tf.keras.applications.MobileNetV2(input_shape=(224, 224, 3), alpha=args.alpha,
                                            include_top=False, weights='imagenet', pooling='avg')
    base.trainable = False
    extractor = tf.keras.Model(inputs, base(scaled, training=False), name='frozen_features')
    base_weights = [p for p in (ROOT / 'cache' / 'keras' / 'models').glob('*.h5') if f'_{args.alpha}_' in p.name]
    save_json(result_dir / 'pretrained_provenance.json', {
        'architecture': 'MobileNetV2', 'alpha': args.alpha, 'weights': 'Keras ImageNet pretrained',
        'source_code': 'https://github.com/keras-team/keras/blob/v3.11.3/keras/src/applications/mobilenet_v2.py',
        'weight_base_url': 'https://storage.googleapis.com/tensorflow/keras-applications/mobilenet_v2/',
        'weight_files': [{'path': str(p), 'sha256': sha256(p)} for p in base_weights],
        'license_note': 'Keras code is Apache-2.0. ImageNet pretraining and downstream data have separate provenance/terms; no blanket commercial-rights assertion.'})
    rng = np.random.default_rng(args.seed)
    training_started = time.monotonic()
    deadline = training_started + args.max_training_seconds
    print('Extracting train-only augmented features; validation has one unchanged view.', flush=True)
    ft, yt, _, xt = features(extractor, tr, labels, args.augmentation_views, args.batch_size, rng)
    fv, yv, quality, xv = features(extractor, va, labels, 1, args.batch_size, rng)
    np.savez_compressed(result_dir / 'cached_features.npz', train=ft, train_labels=yt, validation=fv, validation_labels=yv)
    head = tf.keras.Sequential([
        tf.keras.Input(shape=(ft.shape[1],)),
        tf.keras.layers.Dropout(args.dropout, seed=args.seed),
        tf.keras.layers.Dense(len(labels), activation='softmax', kernel_regularizer=tf.keras.regularizers.l2(args.l2))
    ], name='classifier')
    head.compile(optimizer=tf.keras.optimizers.Adam(args.learning_rate), loss='sparse_categorical_crossentropy')
    counts = np.bincount(yt, minlength=len(labels))
    weights = (len(yt) / (len(labels) * counts))[yt].astype(np.float32)
    if args.balance_source_families:
        # Give each class equal total weight and each source family equal weight
        # within that class, without inspecting validation/holdout outcomes.
        if any(not row.get('source_family') for row in tr):
            raise ValueError('--balance-source-families requires source_family on every training row')
        from collections import Counter
        keys = [(row['label'], row['source_family']) for row in tr for _ in range(args.augmentation_views)]
        key_counts = Counter(keys)
        families = {label: len({family for lab, family in keys if lab == label}) for label in labels}
        weights = np.array([len(keys)/(len(labels)*families[label]*key_counts[label, family]) for label, family in keys], dtype=np.float32)
        save_json(result_dir / 'sample_weighting.json', {'method': 'equal class total, equal source-family total within class',
                  'counts': {label+'/'+family: count for (label, family), count in key_counts.items()},
                  'min_weight': float(weights.min()), 'max_weight': float(weights.max())})
    best_loss, best_weights, best_epoch, stale, history = float('inf'), None, 0, 0, []
    for epoch in range(args.epochs):
        if best_weights is not None and time.monotonic() >= deadline:
            break
        order = rng.permutation(len(ft))
        head.reset_metrics()
        for start in range(0, len(order), args.batch_size):
            ids = order[start:start+args.batch_size]
            head.train_on_batch(ft[ids], yt[ids], sample_weight=weights[ids])
        pv = head(fv, training=False).numpy()
        pt = head(ft, training=False).numpy()
        val_loss = float(-np.log(np.clip(pv[np.arange(len(yv)), yv], 1e-7, 1)).mean())
        history.append({'epoch': epoch + 1, 'validation_cross_entropy': val_loss,
                        'validation_accuracy': float((pv.argmax(1) == yv).mean()),
                        'train_augmented_accuracy': float((pt.argmax(1) == yt).mean())})
        print(f'Epoch {epoch+1}: validation_cross_entropy={val_loss:.6f}', flush=True)
        if val_loss < best_loss - args.min_delta:
            best_loss, best_weights, best_epoch, stale = val_loss, head.get_weights(), epoch + 1, 0
        else:
            stale += 1
        if stale >= args.patience:
            break
    head.set_weights(best_weights)
    save_csv(result_dir / 'history.csv', history)
    fine_tune_info = {'enabled': False, 'selected_stage': 'head_warmup', 'selected_stage_epoch': best_epoch,
                      'selected_validation_loss': best_loss}
    if args.finetune_epochs:
        fine_tune_info = finetune(tf, extractor, base, head, xt, yt, xv, yv, weights,
                                 args, rng, deadline, result_dir, best_loss, best_epoch)
    training_seconds = time.monotonic() - training_started
    model = tf.keras.Model(inputs, head(extractor(inputs), training=False), name='screen_damage')
    model.save(model_dir / 'screen_damage.keras')
    # A fixed serving signature yields an exact [1,224,224,3] mobile contract.
    class Serving(tf.Module):
        def __init__(self, keras_model):
            super().__init__()
            self.model = keras_model

        @tf.function(input_signature=[tf.TensorSpec([1, 224, 224, 3], tf.float32, name='rgb_0_255')])
        def serve(self, rgb):
            return {'probabilities': self.model(rgb, training=False)}

    serving = Serving(model)
    saved_model = model_dir / 'saved_model'
    tf.saved_model.save(serving, str(saved_model), signatures={'serving_default': serving.serve})
    # TF 2.20/Keras 3 SavedModel conversion on Windows can leave READ_VARIABLE
    # operations uninitialized in TFLite. Freeze the already trained weights
    # into the serving graph first; never substitute random or dummy weights.
    from tensorflow.python.framework.convert_to_constants import convert_variables_to_constants_v2
    frozen = convert_variables_to_constants_v2(serving.serve.get_concrete_function())
    tf.io.write_graph(frozen.graph.as_graph_def(), str(model_dir), 'frozen_graph.pb', as_text=False)
    converter = tf.lite.TFLiteConverter.from_concrete_functions([frozen])
    converter.optimizations = []
    converter.target_spec.supported_ops = [tf.lite.OpsSet.TFLITE_BUILTINS]
    converter.inference_input_type = tf.float32
    converter.inference_output_type = tf.float32
    lite_path = model_dir / 'screen_damage.tflite'
    lite_path.write_bytes(converter.convert())
    plite = lite_predict(tf, lite_path, xv, labels)
    pkeras = model(xv, training=False).numpy()
    error = float(np.max(np.abs(plite - pkeras)))
    if not np.isfinite(plite).all() or not np.isfinite(pkeras).all() or error > 1e-4 or not np.array_equal(plite.argmax(1), pkeras.argmax(1)):
        raise ValueError(f'TFLite parity check failed: {error}')
    eligible = np.array([not reason for reason in quality])
    research_thresholds, calibration = choose_thresholds(yv[eligible], plite[eligible], labels,
                                                       args.min_precision, args.min_accepted, args.max_validation_invalid_alerts)
    thresholds = dict(research_thresholds)
    if args.advisory_policy == 'crack-only':
        thresholds['no_obvious_crack'] = 1.01
        if 'not_screen' in labels:
            thresholds['not_screen'] = 1.01
    ood_groups = {r['group_id'] for r, keep in zip(va, eligible) if keep and r['label'] == 'not_screen'}
    ood_reasons = []
    if 'not_screen' not in labels:
        ood_reasons.append('No trained not_screen class; unverified images must always abstain')
    elif len(ood_groups) < args.min_ood_groups:
        ood_reasons.append(f'Only {len(ood_groups)} eligible validation negative groups; require {args.min_ood_groups}')
    tentative = metrics(yv, plite, labels, thresholds, quality)
    if tentative['advisory']['observed_not_screen_false_accept_rate'] not in (0.0, None):
        ood_reasons.append('Validation negative photos receive a screen advisory; disable all screen advisories')
    if ood_reasons:
        thresholds.update({label: 1.01 for label in labels[:2]})
    report = metrics(yv, plite, labels, thresholds, quality)
    report['majority_class_baseline_accuracy'] = float((yv == int(counts.argmax())).mean())
    save_json(result_dir / 'validation_metrics.json', report)
    save_csv(result_dir / 'validation_predictions.csv', prediction_rows(va, plite, labels, thresholds, quality))
    save_json(result_dir / 'validation_confusion.json', {'labels': labels, 'matrix': report['confusion_rows_true_columns_argmax']})
    save_json(result_dir / 'threshold_selection.json', {'selection_split': 'validation', 'holdout_used': False,
              'min_empirical_precision': args.min_precision, 'min_accepted': args.min_accepted,
              'minimum_negative_groups': args.min_ood_groups, 'details': calibration,
              'advisory_policy': args.advisory_policy,
              'max_validation_invalid_alerts': args.max_validation_invalid_alerts,
              'research_thresholds': research_thresholds, 'effective_thresholds': thresholds,
              'ood_gate_reasons': ood_reasons, 'note': 'Small-sample empirical tuning is not probability calibration or broad OOD validation.'})
    metadata = {'model_version': version, 'labels': labels, 'thresholds': thresholds,
                'model_sha256': sha256(lite_path), 'status': 'experimental_not_for_production',
                'advisory_only': True, 'changes_pricing': False,
                'input': {'shape': [1, 224, 224, 3], 'dtype': 'float32', 'color_order': 'RGB', 'range': [0, 255],
                          'resize': 'stretch bilinear, no crop or letterbox', 'normalization': 'x/127.5-1 inside graph',
                          'photo_preparation': 'EXIF orientation, max side1280, JPEG quality85; Pillow approximates Dart codec, device pixel parity unverified'},
                'output': {'shape': [1, len(labels)], 'dtype': 'float32', 'activation': 'softmax'},
                'abstention': {'not_screen_always_rejected': True, 'disabled_threshold_sentinel': 1.01,
                               'minimum_side': 256, 'minimum_gray_variance': 100, 'maximum_clipped_fraction': 0.92,
                               'ood_gate_reasons': ood_reasons, 'broad_ood_validated': False},
                'dataset_id': audit['dataset_id'], 'dataset_audit_sha256': config['dataset_audit_sha256'],
                'architecture': {'name': 'MobileNetV2', 'alpha': args.alpha},
                'fine_tuning': fine_tune_info, 'training_seconds': training_seconds,
                'advisory_policy': args.advisory_policy, 'development_only': args.development_only,
                'requires_front_screen_confirmation': args.advisory_policy == 'crack-only',
                'validation_selected_epoch': fine_tune_info['selected_stage_epoch'],
                'validation_selected_stage': fine_tune_info['selected_stage'],
                'head_warmup_selected_epoch': best_epoch,
                'tflite_validation_max_absolute_error': error,
                'release_gate': {'approved': False, 'reasons': ['Small public pilot with source/device confounds',
                                 'Independent target-device and broad OOD validation required',
                                 'Human review required before any repository copy or app integration'] +
                                 (['Contains noncommercial Axon training data'] if audit['noncommercial_sources_present'] else [])}}
    save_json(model_dir / 'screen_damage_metadata.json', metadata)
    selection = {'model_version': version, 'model_dir': str(model_dir), 'results_dir': str(result_dir),
                 'dataset': str(dataset), 'dataset_audit_sha256': config['dataset_audit_sha256'],
                 'model_sha256': metadata['model_sha256'], 'metadata_sha256': sha256(model_dir / 'screen_damage_metadata.json'),
                 'selection_rule': 'Lowest validation cross-entropy epoch; all thresholds fixed before holdout',
                 'best_epoch': fine_tune_info['selected_stage_epoch'], 'selected_stage': fine_tune_info['selected_stage'],
                 'selected_stage_epoch': fine_tune_info['selected_stage_epoch'],
                 'development_only': args.development_only,
                 'frozen_at_utc': utcnow(), 'holdout_used': False}
    save_json(result_dir / 'selection.json', selection)
    card = f'''# Experimental screen crack classifier: {version}

Real transfer learning: ImageNet MobileNetV2 alpha {args.alpha}, classifier warmup
followed by optional upper-block fine-tuning (enabled: {bool(args.finetune_epochs)}),
seed {args.seed}. Selected stage: {fine_tune_info['selected_stage']}, stage epoch
{fine_tune_info['selected_stage_epoch']}. BN parameters/state and lower layers
are frozen. Selection uses only validation cross-entropy. Training seconds:
{training_seconds:.2f}. Development-only prototype: {args.development_only}.
No holdout pixels were loaded by training. Consumed old holdouts reused in
development must never be described as independent test evidence.

Labels: {labels}. Input float32 RGB [1,224,224,3], raw 0..255; internal rescaling.
Stretch bilinear resize, no border trimming. JPEG/resize uses Pillow and is not
yet verified pixel-identical with the Dart camera preparation path.

Validation argmax accuracy: {report['accuracy']:.6f} on {report['n']} photos.
Validation advisory coverage: {report['advisory']['coverage']:.6f}.
These are development-set results, not a test or production claim.
Holdout results, once evaluated, are in results/{version}/evaluation/.

The manifest, group allocations, source/license evidence, duplicate merges,
environment lock, code snapshot, pretrained weight hashes, predictions and
threshold-selection audit are retained externally. See provenance.json and
dataset.json for exact counts, attribution and exclusions. Training image
rights do not imply a blanket commercial license for the resulting model.

Intended use: noncommercial experimental advisory about obvious visible cracks.
Never change pricing, grading, acceptance, or a user's answers automatically.
No-obvious-crack is not a functional, pristine-glass or safety certification.
Not-screen training covers only the reviewed negative views; unrelated objects,
screenshots, protectors, glare, tablets and novel backgrounds remain unvalidated.
Tiny samples, source/background artifacts and uncertain device IDs prohibit a
production-readiness claim. pHash and manual grouping cannot prove independence.

Release approved: **false**. No model is copied to the app by this pipeline.
Binary runs disable both advisory classes without verified screen input;
three-class runs may also disable outputs for inadequate validation evidence.
Threshold 1.01 means disabled, never clamp it to 1.0.
'''
    (model_dir / 'MODEL_CARD.md').write_text(card, encoding='utf-8')
    save_json(model_dir / 'artifact_hashes.json', {p.relative_to(model_dir).as_posix(): sha256(p) for p in model_dir.rglob('*') if p.is_file()})
    save_json(result_dir / 'status.json', {'status': 'trained_export_verified', 'completed_at_utc': utcnow(),
              'model_dir': str(model_dir), 'holdout_evaluated': False})
    print(f'Trained and exported: {model_dir}; holdout remains untouched.', flush=True)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--dataset', required=True)
    p.add_argument('--model-version', required=True)
    p.add_argument('--alpha', type=float, choices=(0.35, 0.5, 1.0), default=0.35)
    p.add_argument('--seed', type=int, default=20261106)
    p.add_argument('--epochs', type=int, default=50)
    p.add_argument('--patience', type=int, default=8)
    p.add_argument('--batch-size', type=int, default=16)
    p.add_argument('--threads', type=int, default=2)
    p.add_argument('--augmentation-views', type=int, default=3)
    p.add_argument('--dropout', type=float, default=0.25)
    p.add_argument('--l2', type=float, default=0.001)
    p.add_argument('--learning-rate', type=float, default=0.001)
    p.add_argument('--min-precision', type=float, default=0.9)
    p.add_argument('--min-accepted', type=int, default=5)
    p.add_argument('--min-ood-groups', type=int, default=3)
    p.add_argument('--max-validation-invalid-alerts', type=int, default=0)
    p.add_argument('--finetune-epochs', type=int, default=0, help='0 preserves frozen-feature training')
    p.add_argument('--finetune-from-block', type=int, choices=range(1, 17), default=13)
    p.add_argument('--finetune-learning-rate', type=float, default=1e-5)
    p.add_argument('--finetune-patience', type=int, default=4)
    p.add_argument('--min-delta', type=float, default=1e-7)
    p.add_argument('--max-training-seconds', type=float, default=600, help='Wall-time cap checked between batches/epochs; export is additional')
    p.add_argument('--advisory-policy', choices=('all-screen-labels', 'crack-only'), default='all-screen-labels')
    p.add_argument('--development-only', action='store_true', help='Prototype only; cannot evaluate as a fresh holdout candidate')
    p.add_argument('--balance-source-families', action='store_true', help='Balance source_family within training labels to reduce source domination')
    args = p.parse_args()
    if min(args.epochs, args.patience, args.batch_size, args.threads, args.augmentation_views, args.min_accepted, args.min_ood_groups) < 1:
        p.error('Counts must be positive')
    if not (0 < args.min_precision <= 1 and 0 <= args.dropout < 1 and args.l2 >= 0 and args.learning_rate > 0):
        p.error('Invalid training/threshold parameters')
    if args.finetune_epochs < 0 or args.finetune_patience < 1 or args.finetune_learning_rate <= 0 or args.max_training_seconds <= 0 or args.min_delta < 0 or args.max_validation_invalid_alerts < 0:
        p.error('Invalid fine-tuning/time-limit parameters')
    try:
        train(args)
    except Exception as exc:
        result = ROOT / 'results' / version_name(args.model_version)
        if result.exists() and not (result / 'selection.json').exists():
            save_json(result / 'status.json', {'status': 'failed', 'error': str(exc), 'at_utc': utcnow()})
        raise


if __name__ == '__main__':
    main()
