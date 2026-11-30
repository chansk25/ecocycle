"""Record the manual check of the frozen test set (2026-12-01).

Every test photo was viewed as a device crop. Photos that do not show a
front screen, or that repeat another test photo's device, leave the test
set. They are not moved into training.
"""
import collections, csv, json
from pathlib import Path
ROOT = Path(__file__).parent
REMOVE = {
    'cracked': {25: 'back of device', 51: 'back of device', 52: 'back of device',
                53: 'edge close-up', 54: 'edge close-up, no screen', 56: 'back of device',
                67: 'back of device', 68: 'back of device', 69: 'back of device'},
    'no_obvious_crack': {2: 'same device as another test photo', 3: 'back of device',
                         12: 'back of device', 13: 'back of device', 15: 'back of device',
                         24: 'illustration, not a photo', 25: 'back of device', 44: 'back of device',
                         45: 'loose display part', 53: 'back of device', 64: 'edge close-up',
                         65: 'printed advert', 68: 'back of device'},
    'display_defect': {1: 'same device as another test photo', 2: 'same device as another test photo',
                       18: 'same device as another test photo', 21: 'same device as another test photo',
                       24: 'same device as another test photo'},
}
rows = list(csv.DictReader((ROOT / 'splits.csv').open(encoding='utf-8')))
index = collections.Counter()
log = []
for r in rows:
    if r['split'] != 'test':
        continue
    i = index[r['label']]; index[r['label']] += 1
    reason = REMOVE[r['label']].get(i)
    if reason:
        r['split'] = 'removed_from_test'
        log.append(dict(file=r['file'], label=r['label'], reason=reason))
with (ROOT / 'splits.csv').open('w', newline='', encoding='utf-8') as f:
    w = csv.DictWriter(f, fieldnames=list(rows[0])); w.writeheader(); w.writerows(rows)
with (ROOT / 'test_review.csv').open('w', newline='', encoding='utf-8') as f:
    w = csv.DictWriter(f, fieldnames=['file', 'label', 'reason']); w.writeheader(); w.writerows(log)
counts = {s: dict(collections.Counter(r['label'] for r in rows if r['split'] == s)) for s in ('train', 'validation', 'test', 'removed_from_test')}
(ROOT / 'summary.json').write_text(json.dumps(counts, indent=2))
print(json.dumps(counts, indent=2))
