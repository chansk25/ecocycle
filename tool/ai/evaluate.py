"""Evaluate one frozen candidate once on a dataset's holdout (never tune here)."""
import argparse
import json
import sys
from pathlib import Path

sys.dont_write_bytecode = True
from ai_common import (external, load_rgb, metrics, prediction_rows, quality_reason,
                       read_json, save_csv, save_json, sha256, utcnow, verify_dataset)
from train import lite_predict, tensorflow


def evaluate(args):
    import numpy as np
    run = external(args.run)
    selection = read_json(run / 'selection.json')
    if selection.get('development_only'):
        raise ValueError('Development-only prototype cannot consume a holdout')
    dataset = external(selection['dataset'])
    audit, all_rows = verify_dataset(dataset)
    if sha256(dataset / 'dataset.json') != selection['dataset_audit_sha256']:
        raise ValueError('Dataset audit changed after training')
    model_dir = external(selection['model_dir'])
    model_path, meta_path = model_dir / 'screen_damage.tflite', model_dir / 'screen_damage_metadata.json'
    if sha256(model_path) != selection['model_sha256'] or sha256(meta_path) != selection['metadata_sha256']:
        raise ValueError('Model or thresholds changed after selection was frozen')
    metadata = read_json(meta_path)
    # Dataset-wide lock prevents using the same holdout to compare candidates.
    lock = dataset / 'holdout_evaluation_lock.json'
    identity = {'selection_sha256': sha256(run / 'selection.json'), 'model_sha256': selection['model_sha256'],
                'metadata_sha256': selection['metadata_sha256'], 'run': str(run)}
    if lock.exists():
        old = read_json(lock)
        if any(old.get(k) != v for k, v in identity.items()):
            raise ValueError('Holdout already assigned to another candidate. Do not compare models on it.')
        if (run / 'evaluation' / 'complete.json').exists():
            complete = read_json(run / 'evaluation' / 'complete.json')
            for name, digest in complete['artifacts_sha256'].items():
                if sha256(run / 'evaluation' / name) != digest:
                    raise ValueError(f'Completed holdout artifact changed: {name}')
            save_json(run / 'status.json', {'status': 'trained_export_verified_and_evaluated',
                      'model_dir': str(model_dir), 'holdout_evaluated': True,
                      'evaluation_complete': str(run / 'evaluation' / 'complete.json'),
                      'release_approved': False})
            print('Holdout evaluation already complete; read the existing results.')
            return
        if not args.resume:
            raise ValueError('Interrupted evaluation exists. --resume uses the identical frozen selection only.')
    else:
        with lock.open('x', encoding='utf-8') as f:
            json.dump(dict(identity, started_at_utc=utcnow()), f, indent=2)
    out = run / 'evaluation'
    out.mkdir(exist_ok=True)
    tf = tensorflow(20261106, 2)
    labels, thresholds = metadata['labels'], metadata['thresholds']
    rows = [r for r in all_rows if r['split'] == 'holdout']
    images = np.stack([load_rgb(r) for r in rows])
    quality = [quality_reason(row, rgb) for row, rgb in zip(rows, images)]
    probabilities = lite_predict(tf, model_path, images, labels)
    y = np.array([labels.index(r['label']) for r in rows])
    report = metrics(y, probabilities, labels, thresholds, quality)
    report.update({'model_version': selection['model_version'], 'model_sha256': selection['model_sha256'],
                   'thresholds_frozen_before_holdout': True, 'quality_rejects': sum(bool(r) for r in quality),
                   'independent_groups': len({r['group_id'] for r in rows}),
                   'release_approved': False, 'evaluation_split': 'holdout'})
    report['freshness_checks'] = audit.get('fresh_holdout_checks', [])
    report['consumed_prior_data_role'] = 'development-only in this iteration' if audit.get('fresh_holdout_checks') else 'see dataset audit; not asserted fresh against prior experiments'
    save_json(out / 'metrics.json', report)
    save_csv(out / 'predictions.csv', prediction_rows(rows, probabilities, labels, thresholds, quality))
    save_json(out / 'confusion.json', {'labels': labels, 'matrix': report['confusion_rows_true_columns_argmax']})
    # Report source-family breakdown, not a source-held-out experiment claim.
    breakdown = {}
    families = [r.get('source_family') or r['source'] for r in rows]
    for family in sorted(set(families)):
        indices = [i for i, x in enumerate(families) if x == family]
        breakdown[family] = metrics(y[indices], probabilities[indices], labels, thresholds, [quality[i] for i in indices])
    save_json(out / 'source_breakdown.json', {'note': 'Descriptive subsets of grouped holdout; not source-held-out validation.', 'sources': breakdown})
    # Cluster bootstrap preserves dependence of photos sharing a device group.
    rng = np.random.default_rng(20261106)
    groups = sorted({r['group_id'] for r in rows})
    index_by_group = {g: [i for i, r in enumerate(rows) if r['group_id'] == g] for g in groups}
    values = []
    for _ in range(2000):
        indices = [i for g in rng.choice(groups, len(groups), replace=True) for i in index_by_group[g]]
        values.append(float((probabilities[indices].argmax(1) == y[indices]).mean()))
    save_json(out / 'group_bootstrap.json', {'metric': 'argmax_accuracy', 'replicates': 2000, 'seed': 20261106,
              'percentile_95': np.quantile(values, [0.025, 0.975]).tolist(),
              'limitations': 'Descriptive small-sample group bootstrap, not a guarantee; group identity uncertain.'})
    summary = f'''# Frozen holdout evaluation

Model: {selection['model_version']}. Evaluated {len(rows)} photos in {len(groups)} groups.
Argmax accuracy: {report['accuracy']:.6f}; macro F1: {report['macro_f1']:.6f}.
Advisory coverage after frozen thresholds and quality gates: {report['advisory']['coverage']:.6f}.
Advisory accepted: {report['advisory']['accepted']}.
Actual cracked photos receiving a crack advisory: {report['crack_advisory']['true_crack_alerts']} / {report['crack_advisory']['reviewed_cracked_count']}.
False crack advisories on reviewed no-obvious-crack fronts: {report['crack_advisory']['false_alerts_on_no_obvious_crack']} / {report['crack_advisory']['reviewed_no_obvious_crack_count']}.
False crack advisories on invalid views/objects: {report['crack_advisory']['false_alerts_on_invalid']} / {report['crack_advisory']['reviewed_invalid_count']}.
Quality-rejected photos: {report['quality_rejects']}.
These are actual TFLite predictions. No threshold, epoch, or model was chosen using this holdout.

Experimental only. Not a representative phone-camera benchmark; publisher provenance,
black screenshot bands, source confounds, weak device identity and narrow rear/side
negatives remain limitations. No source-held-out or general OOD performance claim.
Release approval remains false and no weights were copied to the repository.
Pricing and application code were not changed by these scripts.
'''
    (out / 'REPORT.md').write_text(summary, encoding='utf-8')
    save_json(out / 'complete.json', dict(identity, completed_at_utc=utcnow(),
               artifacts_sha256={p.name: sha256(p) for p in out.iterdir() if p.is_file()}))
    save_json(run / 'status.json', {'status': 'trained_export_verified_and_evaluated',
              'model_dir': str(model_dir), 'holdout_evaluated': True,
              'evaluation_complete': str(out / 'complete.json'), 'release_approved': False})
    print(json.dumps(report, indent=2))


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--run', required=True, help='External results/version directory containing frozen selection.json')
    p.add_argument('--resume', action='store_true')
    evaluate(p.parse_args())


if __name__ == '__main__':
    main()
