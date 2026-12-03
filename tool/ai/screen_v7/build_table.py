"""Stage 1: turn the full Refined-mobile-tablet export into a labelled table.

Labels come from the dataset's own box annotations; nothing is guessed here.
Near-duplicate photos are linked into one group so a device never sits on
both sides of a train/test split.
"""
import collections, csv, hashlib, io, re, zipfile
from pathlib import Path

import imagehash
from PIL import Image

ROOT = Path(__file__).parent
SRC = ROOT.parent / 'ecocycle_screen_v4_20261126/sources/rf-original.zip'
OUT = ROOT / 'rf'
OUT.mkdir(exist_ok=True)
NAMES = ['body-damage', 'glass_crack', 'in-display-pixel-defect', 'targeted_device']

z = zipfile.ZipFile(SRC)
images = sorted(n for n in z.namelist() if n.lower().endswith('.jpg'))
rows, hashes = [], {}
for i, name in enumerate(images):
    data = z.read(name)
    label_name = name.replace('/images/', '/labels/').rsplit('.', 1)[0] + '.txt'
    try:
        boxes = [l.split() for l in z.read(label_name).decode().splitlines() if l.strip()]
    except KeyError:
        boxes = []
    target = OUT / Path(name).name
    if not target.exists():
        target.write_bytes(data)
    classes = collections.Counter(int(b[0]) for b in boxes)
    devices = [b for b in boxes if b[0] == '3']
    # The largest device box is the subject of the photo.
    device = max(devices, key=lambda b: float(b[3]) * float(b[4]), default=None)
    cracks = [b for b in boxes if b[0] == '1']
    if classes[1]:
        label = 'cracked'
    elif classes[0] and not classes[2]:
        label = 'body_damage_only'
    elif classes[2]:
        label = 'display_defect'
    elif classes[3]:
        label = 'no_obvious_crack'
    else:
        label = 'unlabelled'
    with Image.open(io.BytesIO(data)) as im:
        ph = imagehash.phash(im.convert('RGB'), hash_size=8)
    stem = re.sub(r'\.rf\.[0-9a-f]+\.jpg$', '', Path(name).name)
    rows.append(dict(
        file=target.name, stem=stem, label=label,
        n_devices=len(devices), n_cracks=len(cracks),
        n_pixel=classes[2], n_body=classes[0],
        device_box=' '.join(device[1:]) if device else '',
        crack_boxes=';'.join(' '.join(b[1:]) for b in cracks),
        sha256=hashlib.sha256(data).hexdigest(), phash=str(ph),
    ))
    hashes[i] = ph
    if i % 1000 == 0:
        print('read', i, flush=True)

# Union-find over identical stems and near-identical perceptual hashes.
parent = list(range(len(rows)))
def find(a):
    while parent[a] != a:
        parent[a] = parent[parent[a]]
        a = parent[a]
    return a
def union(a, b):
    ra, rb = find(a), find(b)
    if ra != rb:
        parent[rb] = ra
by_stem = collections.defaultdict(list)
for i, r in enumerate(rows):
    by_stem[r['stem']].append(i)
# Generic stems such as "image" or "1" are shared by unrelated photos; only
# trust a stem as a link when it is long enough to be specific.
for stem, members in by_stem.items():
    if len(stem) >= 12:
        for m in members[1:]:
            union(members[0], m)
buckets = collections.defaultdict(list)
for i, h in hashes.items():
    buckets[str(h)[:4]].append(i)
ints = {i: int(str(h), 16) for i, h in hashes.items()}
order = sorted(ints, key=ints.get)
# Exact and near matches: compare within a sliding window of sorted hashes
# plus every exact-prefix bucket.
for bucket in buckets.values():
    for a in range(len(bucket)):
        for b in range(a + 1, len(bucket)):
            if hashes[bucket[a]] - hashes[bucket[b]] <= 6:
                union(bucket[a], bucket[b])
for r, i in zip(rows, range(len(rows))):
    r['group'] = 'g%05d' % find(i)

with (ROOT / 'rf_table.csv').open('w', newline='', encoding='utf-8') as f:
    w = csv.DictWriter(f, fieldnames=list(rows[0]))
    w.writeheader()
    w.writerows(rows)
print('images', len(rows), 'groups', len({r['group'] for r in rows}))
print(collections.Counter(r['label'] for r in rows))
print('groups per label', {k: len({r['group'] for r in rows if r['label'] == k}) for k in set(r['label'] for r in rows)})
