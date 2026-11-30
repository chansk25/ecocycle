"""Stage 1: filter the table to usable photos and freeze the splits.

A photo is usable when one device clearly fills the frame. The test set is
chosen by group, so no photographed device appears on both sides.
"""
import collections, csv, json, random
from pathlib import Path

import imagehash
from PIL import Image

ROOT = Path(__file__).parent
rows = list(csv.DictReader((ROOT / 'rf_table.csv').open(encoding='utf-8')))

def area(spec):
    cx, cy, w, h = map(float, spec.split())
    return w * h

def overlaps(a, b):
    ax, ay, aw, ah = map(float, a.split()); bx, by, bw, bh = map(float, b.split())
    return abs(ax - bx) * 2 < aw + bw and abs(ay - by) * 2 < ah + bh

reasons = collections.Counter()
usable = []
for r in rows:
    if r['label'] in ('unlabelled', 'body_damage_only'):
        reasons['no screen label'] += 1; continue
    if not r['device_box']:
        reasons['no device box'] += 1; continue
    if area(r['device_box']) < 0.14:
        reasons['device too small'] += 1; continue
    if int(r['n_devices']) > 2:
        reasons['several devices'] += 1; continue
    if r['label'] == 'cracked' and not any(
        overlaps(c, r['device_box']) for c in r['crack_boxes'].split(';') if c
    ):
        reasons['crack outside device'] += 1; continue
    usable.append(r)

# Photos that match the earlier 30-photo holdout stay out of training, so
# that set remains a fair old-versus-new comparison.
old = list(csv.DictReader((ROOT.parent / 'ecocycle_scratches_v6_20261126/dataset.csv').open(encoding='utf-8-sig')))
old_hold = [o for o in old if o['split'] == 'holdout']
old_hashes = []
for o in old_hold:
    try:
        with Image.open(o['path']) as im:
            old_hashes.append(imagehash.phash(im.convert('RGB'), hash_size=8))
    except OSError:
        pass
blocked = set()
for r in usable:
    h = imagehash.hex_to_hash(r['phash'])
    if any(h - o <= 8 for o in old_hashes):
        blocked.add(r['group'])
usable = [r for r in usable if r['group'] not in blocked]
reasons['matches old holdout'] = len(blocked)

by_group = collections.defaultdict(list)
for r in usable:
    by_group[r['group']].append(r)
# A group takes the most serious label any of its photos carries.
rank = {'cracked': 2, 'display_defect': 1, 'no_obvious_crack': 0}
group_label = {g: max((x['label'] for x in v), key=rank.get) for g, v in by_group.items()}
rng = random.Random(20261201)
split = {}
for label, n_test, val_share in [('cracked', 70, .10), ('no_obvious_crack', 70, .10), ('display_defect', 30, .10)]:
    groups = sorted(g for g, l in group_label.items() if l == label)
    rng.shuffle(groups)
    # Small groups in the test set keep it close to one photo per device.
    singles = [g for g in groups if len(by_group[g]) == 1]
    test = singles[:n_test]
    rest = [g for g in groups if g not in set(test)]
    n_val = int(len(rest) * val_share)
    for g in test: split[g] = 'test'
    for g in rest[:n_val]: split[g] = 'validation'
    for g in rest[n_val:]: split[g] = 'train'
for r in usable:
    r['split'] = split[r['group']]

with (ROOT / 'splits.csv').open('w', newline='', encoding='utf-8') as f:
    w = csv.DictWriter(f, fieldnames=list(usable[0]))
    w.writeheader(); w.writerows(usable)
summary = {
    'usable': len(usable), 'excluded': dict(reasons),
    'photos': {s: dict(collections.Counter(r['label'] for r in usable if r['split'] == s)) for s in ('train', 'validation', 'test')},
    'groups': {s: len({r['group'] for r in usable if r['split'] == s}) for s in ('train', 'validation', 'test')},
    'old_holdout_photos': len(old_hold),
}
(ROOT / 'summary.json').write_text(json.dumps(summary, indent=2))
print(json.dumps(summary, indent=2))
