"""Score a separately reviewed challenge set using an already frozen pilot.

No fitting, threshold selection, seed-holdout inference, or model writes occur.
"""
import argparse
import json
import platform
import shutil
import subprocess
import sys

sys.dont_write_bytecode = True
from ai_common import (ROOT, external, load_rgb, prediction_rows, quality_reason,
                       read_csv, read_json, save_csv, save_json, sha256, utcnow, version_name,
                       decisions, wilson)
from train import lite_predict, tensorflow


def evaluate(args):
    import numpy as np
    model_dir, dataset = external(args.model_dir), external(args.dataset)
    policy = read_json(model_dir / 'pilot_selection.json')
    meta_path, model_path = model_dir / 'screen_damage_metadata.json', model_dir / 'screen_damage.tflite'
    metadata = read_json(meta_path)
    model_hash, meta_hash = sha256(model_path), sha256(meta_path)
    if model_hash != policy['model_sha256'] or meta_hash != policy['metadata_sha256']:
        raise ValueError('Model or metadata differs from frozen pilot selection')
    if metadata['model_sha256'] != model_hash or metadata['thresholds'] != policy['thresholds']:
        raise ValueError('Pilot model/threshold identity mismatch')
    if metadata['thresholds'] != {'no_obvious_crack': 1.01, 'cracked': 0.9, 'not_screen': 1.01}:
        raise ValueError('This evaluator requires the user-frozen crack-only 0.90 policy')
    audit = read_json(dataset / 'dataset.json')
    if audit.get('role') != 'external_challenge' or not audit.get('external_overlap_check'):
        raise ValueError('Prepare this set with --external-against the original grouped seed')
    for filename, digest in audit['files_sha256'].items():
        if sha256(dataset / filename) != digest:
            raise ValueError(f'External dataset changed after freezing: {filename}')
    seed = external(audit['external_overlap_check']['dataset'])
    seed_hash = sha256(seed / 'dataset.json')
    if seed_hash != audit['external_overlap_check']['dataset_audit_sha256'] or seed_hash != metadata['dataset_audit_sha256']:
        raise ValueError('Overlap check is not against the actual training seed')
    rows = read_csv(dataset / 'splits.csv')
    if not rows or any(r['split'] != 'external_challenge' for r in rows):
        raise ValueError('Challenge set must contain only external-evaluation rows')
    if any(r['label'] not in metadata['labels'] for r in rows):
        raise ValueError('Unknown external label')
    out = external(ROOT / 'results' / version_name(metadata['model_version']) / version_name(audit['dataset_id']))
    identity = {'model_sha256': model_hash, 'metadata_sha256': meta_hash,
                'pilot_selection_sha256': sha256(model_dir / 'pilot_selection.json'),
                'dataset_audit_sha256': sha256(dataset / 'dataset.json'), 'output': str(out)}
    lock = dataset / 'external_evaluation_lock.json'
    if lock.exists():
        previous = read_json(lock)
        if any(previous.get(k) != v for k, v in identity.items()):
            raise ValueError('External set was already assigned to a different frozen candidate')
        if (out / 'complete.json').exists():
            complete = read_json(out / 'complete.json')
            for name, digest in complete['files_sha256'].items():
                if sha256(out / name) != digest:
                    raise ValueError(f'Completed evaluation artifact changed: {name}')
            print(f'Already evaluated; read {out}')
            return
        if not args.resume:
            raise ValueError('Interrupted evaluation: --resume requires identical frozen artifacts')
    else:
        with lock.open('x', encoding='utf-8') as f:
            json.dump(dict(identity, started_at_utc=utcnow()), f, indent=2)
    out.mkdir(parents=True, exist_ok=True)
    # Keep exact evaluation implementation without modifying the training snapshot.
    code = out / 'code'
    code.mkdir(exist_ok=True)
    for path in [__file__, __import__('ai_common').__file__, __import__('train').__file__]:
        shutil.copy2(path, code)
    for name in ('manifest.csv', 'splits.csv', 'provenance.json', 'dataset.json'):
        shutil.copy2(dataset / name, out / name)
    tf = tensorflow(20261106, 2)
    save_json(out / 'environment.json', {'python': sys.version, 'platform': platform.platform(),
              'tensorflow': tf.__version__, 'keras': tf.keras.__version__, 'numpy': np.__version__,
              'cpu_only': True, 'threads': 2})
    (out / 'environment.lock.txt').write_text(subprocess.check_output([sys.executable, '-m', 'pip', 'freeze'], text=True), encoding='utf-8')
    labels, thresholds = metadata['labels'], metadata['thresholds']
    images = np.stack([load_rgb(r) for r in rows])
    quality = [quality_reason(r, rgb) for r, rgb in zip(rows, images)]
    probabilities = lite_predict(tf, model_path, images, labels)
    raw_decision = decisions(probabilities, labels, thresholds)
    decision = ['inconclusive' if reason else d for reason, d in zip(quality, raw_decision)]
    y = np.array([labels.index(r['label']) for r in rows])
    argmax = probabilities.argmax(1)
    positive = np.array([r['label'] == 'cracked' for r in rows])
    eligible = np.array([not reason for reason in quality])
    alert = np.array([d == 'cracked' for d in decision])
    n_positive, n_negative = int(positive.sum()), int((~positive).sum())
    tp, fp = int((alert & positive).sum()), int((alert & ~positive).sum())
    fn, tn = n_positive-tp, n_negative-fp
    report = {'model_version': metadata['model_version'], **identity, 'evaluated_at_utc': utcnow(),
              'model_and_thresholds_changed': False, 'threshold_cracked': thresholds['cracked'],
              'new_external_source': True, 'old_seed_holdout_reused': False,
              'policy_created_after_original_holdout_evaluation': True,
              'n': len(rows), 'groups': len({r['group_id'] for r in rows}),
              'labels_present': {label: sum(r['label'] == label for r in rows) for label in labels},
              'quality_rejects': int((~eligible).sum()),
              'raw_argmax_confusion_rows_true_columns_predicted': [[int(((y == a) & (argmax == b)).sum()) for b in range(len(labels))] for a in range(len(labels))],
              'label_order': labels,
              'crack_argmax_recall': float((argmax[positive] == labels.index('cracked')).mean()) if n_positive else None,
              'crack_advisory': {'true_positive': tp, 'false_negative_or_abstained': fn, 'false_positive': fp, 'true_negative_or_abstained': tn,
                                 'recall_all_reviewed_cracks': tp/n_positive if n_positive else None,
                                 'recall_quality_eligible_cracks': int((alert & positive & eligible).sum())/int((positive & eligible).sum()) if (positive & eligible).any() else None,
                                 'image_level_recall_wilson_95': wilson(tp, n_positive),
                                 'specificity_on_reviewed_noncracks': tn/n_negative if n_negative else None,
                                 'false_positive_rate': fp/n_negative if n_negative else None,
                                 'precision_mixed_sample_only': tp/(tp+fp) if n_positive and n_negative and tp+fp else None},
              'inconclusive': int((~alert).sum()), 'advisory_coverage': float(alert.mean()),
              'interpretation': 'A possible-crack-only challenge evaluation. Inconclusive never means intact. Positive-only samples cannot establish specificity, precision in use, or general OOD performance.',
              'limitations': ['Small manually selected public dataset; distinct source does not imply representative camera traffic.',
                             'Manual device grouping and automated overlap checks reduce but cannot prove absence of all related devices.',
                             'No thresholds, weights or policy changes after seeing these predictions.',
                             'Front confirmation is assumed only for reviewed screen fronts. Invalid-view negatives are intentionally passed through inference as a stress check; actual app must collect user confirmation.',
                             'Image-level intervals ignore within-device dependence; review group bootstrap separately.',
                             'Training includes noncommercial Axon data; academic experimental scope only.']}
    save_json(out / 'metrics.json', report)
    save_csv(out / 'predictions.csv', prediction_rows(rows, probabilities, labels, thresholds, quality))
    save_json(out / 'confusion.json', {'label_order': labels, 'raw_argmax': report['raw_argmax_confusion_rows_true_columns_predicted'],
               'crack_advisory': report['crack_advisory']})
    rng = np.random.default_rng(20261106)
    groups = sorted({r['group_id'] for r in rows})
    groups_to_indices = {g: [i for i, row in enumerate(rows) if row['group_id'] == g] for g in groups}
    samples = []
    for _ in range(2000):
        ids = [i for g in rng.choice(groups, len(groups), replace=True) for i in groups_to_indices[g]]
        if positive[ids].any():
            samples.append(float(alert[ids][positive[ids]].mean()))
    save_json(out / 'group_bootstrap.json', {'metric': 'crack_advisory_recall', 'seed': 20261106, 'replicates': len(samples),
              'percentile_95': np.quantile(samples, [0.025, 0.975]).tolist() if samples else None,
              'interpretation': 'Descriptive uncertainty conditional on this small reviewed set, not a guarantee.'})
    text = f'''# New external DataCluster challenge

Frozen pilot: {metadata['model_version']}; cracked threshold0.90, other advisories disabled.
Weight SHA256: {model_hash}. Metadata SHA256: {meta_hash}.

Evaluated {len(rows)} reviewed images in {len(groups)} groups.
Reviewed cracked positives: {n_positive}; reviewed noncrack negatives: {n_negative}.
Possible-crack advisories: {tp} / {n_positive} actual cracks.
False possible-crack advisories: {fp} / {n_negative} reviewed noncrack/invalid views.
Invalid/noncrack views remaining inconclusive: {tn} / {n_negative}.
Other photos return inconclusive: {report['inconclusive']} total.
Quality rejections: {report['quality_rejects']}.

This policy was frozen after the original strict candidate's holdout was exposed.
That original holdout was neither rerun nor used as an independent estimate for
this policy. This new challenge uses a separately curated source, fixed weights
and fixed thresholds; no fit or adjustment followed the scores.

If there are no negatives, this measures positive crack recall only. Invalid-view
negatives, when present, are deliberately passed through inference to test those
specific views; this does not measure user-confirmation behavior. Without intact
front negatives, intact-screen false positives remain unmeasured. This dataset
does not establish real-use precision or broad OOD rejection. Abstention must
never be interpreted as an intact phone.
Small hand-selected public photos and uncertain physical-device identity limit
generalization. This is an academic, noncommercial experimental advisory with
no authority over price or grading; not production certification.

Full per-image probabilities, decisions, source/license evidence, exact input
hashes, overlap audit, confusion and uncertainty are retained with this report.
Actual Android runtime verification belongs to the parent task, not this report.
'''
    (out / 'REPORT.md').write_text(text, encoding='utf-8')
    if sha256(model_path) != model_hash or sha256(meta_path) != meta_hash:
        raise ValueError('Pilot changed during evaluation; results are not a frozen-policy evaluation')
    save_json(out / 'complete.json', dict(identity, completed_at_utc=utcnow(),
              files_sha256={p.relative_to(out).as_posix(): sha256(p) for p in out.rglob('*') if p.is_file()}))
    print(json.dumps(report, indent=2))


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--model-dir', required=True)
    p.add_argument('--dataset', required=True)
    p.add_argument('--resume', action='store_true')
    evaluate(p.parse_args())


if __name__ == '__main__':
    main()
