"""Shared audit, splitting, metrics and abstention rules. No TensorFlow import."""
import csv
import hashlib
import io
import json
import math
import os
import re
from collections import Counter
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path('F:/StudioProjects1/EcoCycle_AI/screen_damage').resolve()
LABELS = ['no_obvious_crack', 'cracked', 'not_screen']
REQUIRED = ['filepath', 'label', 'group_id', 'source', 'license']


def utcnow():
    return datetime.now(timezone.utc).isoformat()


def external(path):
    path = Path(path).resolve()
    if not path.is_relative_to(ROOT):
        raise ValueError(f'Path must stay under {ROOT}: {path}')
    return path


def version_name(value):
    if not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9_.-]{0,100}', value):
        raise ValueError('Use a simple, unique version name (letters/digits/._-)')
    return value


def sha256(path):
    with Path(path).open('rb') as f:
        return hashlib.file_digest(f, 'sha256').hexdigest()


def save_json(path, value):
    path = external(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    temp = path.with_suffix(path.suffix + '.tmp')
    temp.write_text(json.dumps(value, indent=2, ensure_ascii=False, allow_nan=False) + '\n', encoding='utf-8')
    os.replace(temp, path)


def read_json(path):
    return json.loads(Path(path).read_text(encoding='utf-8-sig'))


def read_csv(path):
    with Path(path).open(encoding='utf-8-sig', newline='') as f:
        return list(csv.DictReader(f))


def save_csv(path, rows, fields=None):
    path = external(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    if fields is None:
        fields = list(dict.fromkeys(k for row in rows for k in row))
    with path.open('w', encoding='utf-8', newline='') as f:
        writer = csv.DictWriter(f, fieldnames=fields)
        writer.writeheader()
        writer.writerows(rows)


def group_split(rows, labels, seed=20261106, fractions=(0.6, 0.2, 0.2), trials=4096):
    """Select allocation using class counts only, never pixels or model outcomes."""
    import numpy as np
    groups = sorted({r['group_id'] for r in rows})
    counts = np.array([[sum(r['group_id'] == g and r['label'] == label for r in rows)
                        for label in labels] for g in groups])
    if any((counts > 0).sum(axis=0) < 3):
        raise ValueError('Need at least three independent groups per label for train/validation/holdout')
    n = len(groups)
    nval, ntest = max(1, round(n * fractions[1])), max(1, round(n * fractions[2]))
    ntrain = n - nval - ntest
    if ntrain < 1:
        raise ValueError('Too few independent groups')
    rng = np.random.default_rng(seed)
    target = np.array(fractions)[:, None] * counts.sum(axis=0)
    best = None
    for _ in range(trials):
        order = rng.permutation(n)
        parts = (order[:ntrain], order[ntrain:ntrain+nval], order[ntrain+nval:])
        actual = np.stack([counts[p].sum(axis=0) for p in parts])
        if (actual == 0).any():
            continue
        score = float(np.square((actual - target) / np.maximum(target, 1)).sum())
        if best is None or score < best[0]:
            best = score, parts
    if best is None:
        raise ValueError('Cannot allocate every label to every split without group leakage')
    assignment = {groups[i]: name for name, part in zip(('train', 'validation', 'holdout'), best[1]) for i in part}
    return [dict(r, split=assignment[r['group_id']]) for r in rows]


def check_splits(rows, labels):
    for field in ('group_id', 'sha256', 'pixel_sha256'):
        owners = {}
        for row in rows:
            value = row[field]
            if value in owners and owners[value] != row['split']:
                raise ValueError(f'Cross-split {field} leakage: {value}')
            owners[value] = row['split']
    for split in ('train', 'validation', 'holdout'):
        if {r['label'] for r in rows if r['split'] == split} != set(labels):
            raise ValueError(f'Every label must occur in {split}')


def split_summary(rows):
    return {s: {'images': sum(r['split'] == s for r in rows),
                'groups': len({r['group_id'] for r in rows if r['split'] == s}),
                'labels': dict(Counter(r['label'] for r in rows if r['split'] == s)),
                'source_by_label': dict(Counter(r['source'] + '/' + r['label'] for r in rows if r['split'] == s))}
            for s in ('train', 'validation', 'holdout')}


def verify_dataset(dataset):
    dataset = external(dataset)
    audit = read_json(dataset / 'dataset.json')
    for filename, digest in audit['files_sha256'].items():
        if sha256(dataset / filename) != digest:
            raise ValueError(f'Prepared dataset changed: {filename}')
    rows = read_csv(dataset / 'splits.csv')
    check_splits(rows, audit['labels'])
    return audit, rows


def load_rgb(row):
    import numpy as np
    from PIL import Image, ImageOps
    path = external(row['filepath'])
    if row.get('sha256') and sha256(path) != row['sha256']:
        raise ValueError(f'Image bytes changed: {path}')
    with Image.open(path) as im:
        im = ImageOps.exif_transpose(im).convert('RGB')
        if max(im.size) > 1280:
            ratio = 1280 / max(im.size)
            im = im.resize(tuple(max(1, round(d * ratio)) for d in im.size), Image.Resampling.BILINEAR)
        buffer = io.BytesIO()
        im.save(buffer, format='JPEG', quality=85)
    buffer.seek(0)
    with Image.open(buffer) as prepared:
        return np.asarray(prepared.convert('RGB').resize((224, 224), Image.Resampling.BILINEAR), dtype=np.float32)


def quality_reason(row, rgb):
    """Mirror app's pre-inference quality gates (not an OOD detector)."""
    width, height = int(row['width']), int(row['height'])
    ratio = min(1.0, 1280 / max(width, height))
    if min(round(width * ratio), round(height * ratio)) < 256:
        return 'minimum_side_below_256'
    gray = rgb.mean(axis=2, dtype='float64')
    if float(gray.var()) < 100:
        return 'low_detail_variance'
    if float(((gray > 248) | (gray < 7)).mean()) > 0.92:
        return 'excessive_clipping'
    return ''


def choose_thresholds(y, probabilities, labels, min_precision=0.9, min_accepted=5, max_invalid_alerts=None):
    """Maximize validation coverage subject to predeclared empirical precision.

    Threshold >1 is an explicit disabled-class sentinel, safe even if a consumer
    ignores all metadata except labels/thresholds. No calibrated OOD claim.
    """
    import numpy as np
    p = np.asarray(probabilities)
    winner = p.argmax(axis=1)
    thresholds, details = {}, {}
    for k, label in enumerate(labels):
        threshold, best = 1.01, None
        for t in sorted(set([0.5] + p[winner == k, k].tolist())):
            if t < 0.5:
                continue
            accepted = (winner == k) & (p[:, k] >= t)
            n = int(accepted.sum())
            correct = int(((np.asarray(y) == k) & accepted).sum())
            invalid_alerts = int(((np.asarray(y) == labels.index('not_screen')) & accepted).sum()) if 'not_screen' in labels and label != 'not_screen' else 0
            if max_invalid_alerts is not None and invalid_alerts > max_invalid_alerts:
                continue
            if n >= min_accepted and correct / n >= min_precision:
                if best is None or n > best['accepted'] or (n == best['accepted'] and t > threshold):
                    threshold = float(t)
                    best = {'accepted': n, 'correct': correct, 'invalid_false_accepts': invalid_alerts, 'empirical_precision': correct / n,
                            'precision_wilson_95': wilson(correct, n)}
        thresholds[label] = threshold
        details[label] = best or {'accepted': 0, 'reason': 'Insufficient validation evidence; class disabled'}
    return thresholds, details


def wilson(correct, n):
    if not n:
        return None
    z, p = 1.959963984540054, correct / n
    center = (p + z*z/(2*n)) / (1 + z*z/n)
    delta = z * math.sqrt(p*(1-p)/n + z*z/(4*n*n)) / (1 + z*z/n)
    return [max(0.0, center-delta), min(1.0, center+delta)]


def decisions(probabilities, labels, thresholds):
    import numpy as np
    p = np.asarray(probabilities)
    if p.ndim != 2 or p.shape[1] != len(labels) or not np.isfinite(p).all():
        raise ValueError('Invalid model probabilities')
    if (p < 0).any() or (p > 1).any() or not np.allclose(p.sum(axis=1), 1, atol=1e-5):
        raise ValueError('Output must be softmax probabilities')
    return [labels[k] if labels[k] != 'not_screen' and float(row[k]) >= thresholds[labels[k]] else 'inconclusive'
            for row in p for k in [int(row.argmax())]]


def metrics(y, probabilities, labels, thresholds, quality_reasons=None):
    import numpy as np
    y, p = np.asarray(y), np.asarray(probabilities)
    pred = p.argmax(axis=1)
    confusion = [[int(((y == a) & (pred == b)).sum()) for b in range(len(labels))] for a in range(len(labels))]
    per_class = {}
    for k, label in enumerate(labels):
        tp, support, selected = confusion[k][k], int((y == k).sum()), int((pred == k).sum())
        precision, recall = tp / selected if selected else 0., tp / support if support else 0.
        per_class[label] = {'support': support, 'precision': precision, 'recall': recall,
                            'f1': 2*precision*recall/(precision+recall) if precision+recall else 0.}
    decision = decisions(p, labels, thresholds)
    if quality_reasons is not None:
        decision = ['inconclusive' if reason else d for reason, d in zip(quality_reasons, decision)]
    accepted = np.array([x != 'inconclusive' for x in decision])
    correct = sum(decision[i] == labels[int(y[i])] for i in range(len(y)) if accepted[i])
    decision_labels = labels + ['inconclusive']
    ood = y == labels.index('not_screen') if 'not_screen' in labels else np.zeros(len(y), dtype=bool)
    cracked = y == labels.index('cracked')
    no_crack = y == labels.index('no_obvious_crack')
    crack_alert = np.array([d == 'cracked' for d in decision])
    return {'n': len(y), 'accuracy': float((y == pred).mean()),
            'accuracy_wilson_95_descriptive_image_level': wilson(int((y == pred).sum()), len(y)),
            'balanced_accuracy': float(np.mean([x['recall'] for x in per_class.values()])),
            'macro_f1': float(np.mean([x['f1'] for x in per_class.values()])),
            'cross_entropy': float(-np.log(np.clip(p[np.arange(len(y)), y], 1e-7, 1)).mean()),
            'labels': labels, 'confusion_rows_true_columns_argmax': confusion, 'per_class': per_class,
            'crack_advisory': {
                'reviewed_cracked_count': int(cracked.sum()), 'true_crack_alerts': int((crack_alert & cracked).sum()),
                'crack_recall': float(crack_alert[cracked].mean()) if cracked.any() else None,
                'reviewed_no_obvious_crack_count': int(no_crack.sum()),
                'false_alerts_on_no_obvious_crack': int((crack_alert & no_crack).sum()),
                'no_obvious_crack_false_alert_rate': float(crack_alert[no_crack].mean()) if no_crack.any() else None,
                'reviewed_invalid_count': int(ood.sum()), 'false_alerts_on_invalid': int((crack_alert & ood).sum()),
                'invalid_false_alert_rate': float(crack_alert[ood].mean()) if ood.any() else None},
            'advisory': {'coverage': float(accepted.mean()), 'accepted': int(accepted.sum()),
                         'selective_accuracy': correct/int(accepted.sum()) if accepted.any() else None,
                         'decision_labels': decision_labels,
                         'confusion_rows_true_columns_decision': [[int(sum(y[i] == a and decision[i] == b for i in range(len(y)))) for b in decision_labels] for a in range(len(labels))],
                         'observed_not_screen_false_accept_rate': float(accepted[ood].mean()) if ood.any() else None},
            'limitations': 'Small grouped sample. Image-level intervals ignore within-device correlation; not a production or general OOD estimate.'}


def prediction_rows(rows, probabilities, labels, thresholds, quality_reasons=None):
    decision = decisions(probabilities, labels, thresholds)
    reasons = quality_reasons or [''] * len(rows)
    return [dict(r, predicted_label=labels[int(p.argmax())], advisory_decision='inconclusive' if reason else d, quality_reject_reason=reason,
                 **{f'p_{label}': float(p[k]) for k, label in enumerate(labels)})
            for r, p, d, reason in zip(rows, probabilities, decision, reasons)]
