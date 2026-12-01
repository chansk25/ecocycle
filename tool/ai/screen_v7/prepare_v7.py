"""Stage 2: one manifest for training and testing.

Targets are three yes/no questions per photo -- cracked glass, display
fault, scratches -- because a screen can show more than one. A target of -1
means the source does not say, and that photo is ignored for that question.
"""
import collections, csv, random, re
from pathlib import Path

ROOT = Path(__file__).parent
INCOMING = ROOT.parents[1] / 'incoming'
rng = random.Random(20261201)
out = []

# 1. Refined-mobile-tablet: splits frozen in stage 1.
for r in csv.DictReader((ROOT / 'splits.csv').open(encoding='utf-8')):
    if r['split'] not in ('train', 'validation', 'test'):
        continue
    cracked = int(r['n_cracks']) > 0
    out.append(dict(
        path=str(ROOT / 'rf' / r['file']), source='refined-mobile-tablet',
        split=r['split'], group='rf-' + r['group'], box=r['device_box'],
        crack=int(cracked), display=int(int(r['n_pixel']) > 0),
        # Scratches were not annotated. An intact screen counts as "none
        # visible"; on a cracked one the answer is unknown.
        scratch=-1 if cracked else 0,
    ))

def yolo(folder):
    for img in sorted((INCOMING / folder).rglob('images/*.jpg')):
        label = Path(str(img).replace('images', 'labels')).with_suffix('.txt')
        boxes = [l.split() for l in label.read_text().splitlines() if l.strip()] if label.exists() else []
        yield img, boxes, re.sub(r'\.rf\.[0-9a-f]+$', '', img.stem)

# 2. mobile_defect: one handheld phone per photo, labelled cracked or good.
for img, boxes, stem in yolo('mobile_defect'):
    kinds = {int(b[0]) for b in boxes}
    if len(boxes) != 1 or kinds == {1}:          # "damaged" is not a screen label
        continue
    out.append(dict(
        path=str(img), source='mobile_defect', group='md-' + stem,
        split='train' if rng.random() < .9 else 'validation',
        box=' '.join(boxes[0][1:5]), crack=int(kinds == {0}), display=0,
        scratch=-1 if kinds == {0} else 0,
    ))

# 3. Mobile Damage Diagnosis: the only source with scratch boxes. Bench
#    photos, many already augmented by the publisher. Crack-only, dead-pixel
#    and unmarked photos from the same source come along so that "looks like
#    this dataset" can never stand in for "is scratched".
by_stem = collections.defaultdict(list)
for img, boxes, stem in yolo('mdd'):
    by_stem[stem].append((img, {int(b[0]) for b in boxes}))
stems = sorted(by_stem)
rng.shuffle(stems)
cut_test, cut_val = int(len(stems) * .12), int(len(stems) * .22)
keep = collections.Counter()
for i, stem in enumerate(stems):
    split = 'test' if i < cut_test else 'validation' if i < cut_val else 'train'
    for img, kinds in by_stem[stem]:
        kind = 'scratch' if 1 in kinds else 'crack' if 2 in kinds else 'pixel' if 0 in kinds else 'none'
        # Every scratch photo; a capped share of the rest.
        if kind != 'scratch' and split == 'train' and keep[kind] >= 260:
            continue
        keep[kind] += split == 'train'
        out.append(dict(
            path=str(img), source='mobile-damage-diagnosis', group='mdd-' + stem,
            split=split, box='', crack=int(2 in kinds), display=int(0 in kinds),
            scratch=int(1 in kinds),
        ))

with (ROOT / 'manifest.csv').open('w', newline='', encoding='utf-8') as f:
    w = csv.DictWriter(f, fieldnames=list(out[0]))
    w.writeheader(); w.writerows(out)
for split in ('train', 'validation', 'test'):
    part = [r for r in out if r['split'] == split]
    print(split, len(part), 'photos |',
          'crack', sum(r['crack'] == 1 for r in part),
          'display', sum(r['display'] == 1 for r in part),
          'scratch', sum(r['scratch'] == 1 for r in part),
          'clear of all three', sum(r['crack'] == 0 and r['display'] == 0 and r['scratch'] == 0 for r in part),
          '|', dict(collections.Counter(r['source'] for r in part)))
groups = collections.defaultdict(set)
for r in out: groups[r['group']].add(r['split'])
assert all(len(v) == 1 for v in groups.values()), 'a group crosses splits'
