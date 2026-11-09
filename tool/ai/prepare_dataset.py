"""Audit reviewed images/provenance and freeze grouped splits before training."""
import argparse
import hashlib
import json
import shutil
import sys
from pathlib import Path

sys.dont_write_bytecode = True
from ai_common import (ROOT, LABELS, REQUIRED, external, group_split, read_csv,
                       read_json, save_csv, save_json, sha256, split_summary,
                       utcnow, version_name, check_splits, verify_dataset)

LICENSES = {'CC0-1.0', 'CC-BY-4.0', 'CC-BY-SA-4.0', 'CC-BY-3.0',
            'CC-BY-SA-3.0', 'CC-BY-2.0', 'CC-BY-SA-2.0', 'CC-BY-SA-2.5',
            'CC-BY-NC-4.0', 'Public-Domain', 'CC-BY-SA-3.0 de',
            'LicenseRef-Commons-public-domain', 'Public-domain'}


def prepare(args):
    import imagehash
    from PIL import Image, ImageOps
    manifest, provenance_path = external(args.manifest), external(args.provenance)
    out = external(ROOT / 'datasets' / version_name(args.dataset_id))
    if args.external_against and args.preassigned_splits:
        raise ValueError('External all-evaluation and preassigned train/validation/holdout modes are mutually exclusive')
    if out.exists():
        raise ValueError(f'Refusing to overwrite frozen dataset: {out}')
    raw = read_csv(manifest)
    if not raw or not set(REQUIRED).issubset(raw[0]):
        raise ValueError('CSV requires filepath,label,group_id,source,license')
    provenance = read_json(provenance_path)
    review = provenance['review']
    if not review.get('completed_at_utc') and provenance.get('created_at_utc') and 'frozen' in provenance.get('version', ''):
        review['completed_at_utc'] = provenance['created_at_utc']
        review['completed_at_utc_basis'] = 'Frozen provenance created_at_utc; original input document retained verbatim'
    for field in ('reviewer', 'completed_at_utc', 'policy', 'grouping_method', 'limitations'):
        if field not in review or (field != 'limitations' and not review[field]):
            raise ValueError(f'Missing manual review attestation: {field}')
    sources = provenance['sources']
    audited_sources, included, excluded = {}, [], []
    for index, raw_row in enumerate(raw):
        row = {k: (v or '').strip() for k, v in raw_row.items()}
        if row['label'] in ('ambiguous', 'exclude') or row.get('review_status') in ('ambiguous', 'exclude', 'excluded'):
            excluded.append(dict(row, exclusion_reason='Manual review exclusion'))
            continue
        if row['label'] not in LABELS or any(not row[k] for k in REQUIRED):
            raise ValueError(f'Invalid required field at CSV row {index + 2}')
        source = sources[row['source']]
        license_id = row['license']
        if license_id not in LICENSES or license_id != source['license']:
            raise ValueError(f'Unreviewed/mismatched license: {license_id}')
        if '-NC-' in license_id and not args.allow_noncommercial:
            raise ValueError('Noncommercial source requires --allow-noncommercial (experimental use only)')
        if row['source'] not in audited_sources:
            for field in ('title', 'author', 'source_url', 'download_url', 'version',
                          'license_url', 'license_evidence_path'):
                if not source.get(field):
                    raise ValueError(f'Missing provenance {row["source"]}.{field}')
            if not (source.get('retrieved_at_utc') or source.get('retrieved_date_utc')):
                raise ValueError(f'Missing retrieval timestamp/date: {row["source"]}')
            for field in ('source_url', 'download_url', 'license_url'):
                if not source[field].startswith(('https://', 'http://')):
                    raise ValueError(f'Expected primary URL for {field}')
            evidence = external(provenance_path.parent / source['license_evidence_path'])
            audited = dict(source, license_evidence_path=str(evidence), license_evidence_sha256=sha256(evidence))
            if source.get('archive_path'):
                archive = external(provenance_path.parent / source['archive_path'])
                digest = sha256(archive)
                if digest != source.get('archive_sha256'):
                    raise ValueError(f'Archive hash mismatch: {archive}')
                audited['archive_path'] = str(archive)
            if source.get('image_path'):
                source_image = external(provenance_path.parent / source['image_path'])
                if sha256(source_image) != source.get('image_sha256'):
                    raise ValueError(f'Provenance image hash mismatch: {source_image}')
            audited_sources[row['source']] = audited
        path = external(manifest.parent / row['filepath'])
        file_hash = sha256(path)
        if row.get('sha256') and file_hash != row['sha256']:
            raise ValueError(f'Image changed after researcher review: {path}')
        if row.get('original_filepath') and row.get('original_sha256'):
            original_path = external(manifest.parent / row['original_filepath'])
            if sha256(original_path) != row['original_sha256']:
                raise ValueError(f'Original image changed after researcher review: {original_path}')
        with Image.open(path) as im:
            if getattr(im, 'is_animated', False):
                raise ValueError(f'Animated images not supported: {path}')
            rgb = ImageOps.exif_transpose(im).convert('RGB')
            width, height = rgb.size
            pixel_hash = hashlib.sha256(f'{width}x{height}:'.encode() + rgb.tobytes()).hexdigest()
            phash = str(imagehash.phash(rgb))
        included.append(dict(row, filepath=str(path), original_group_id=row['group_id'],
                             sha256=file_hash, pixel_sha256=pixel_hash, phash=phash,
                             width=width, height=height))
    if not included:
        raise ValueError('No eligible reviewed images')
    included.sort(key=lambda r: (r['source'], r['filepath']))
    labels = [label for label in LABELS if any(r['label'] == label for r in included)]
    if not args.external_against and labels[:2] != LABELS[:2]:
        raise ValueError('Both cracked and no_obvious_crack are required')
    parent = list(range(len(included)))

    def find(i):
        while parent[i] != i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i

    merges = []
    for i, a in enumerate(included):
        for j in range(i):
            b = included[j]
            exact = a['sha256'] == b['sha256'] or a['pixel_sha256'] == b['pixel_sha256']
            if exact and a['label'] != b['label']:
                raise ValueError(f'Contradictory labels on identical image: {a["filepath"]}, {b["filepath"]}')
            distance = (int(a['phash'], 16) ^ int(b['phash'], 16)).bit_count()
            same_device = a['original_group_id'] == b['original_group_id']
            if exact or same_device or distance <= args.phash_distance:
                parent[find(i)] = find(j)
                if not same_device:
                    merges.append({'a': a['filepath'], 'b': b['filepath'], 'exact': exact,
                                   'phash_distance': distance, 'reason': 'conservative duplicate grouping'})
    members = {}
    for i, row in enumerate(included):
        members.setdefault(find(i), []).append(row['original_group_id'])
    for i, row in enumerate(included):
        key = json.dumps(sorted(set(members[find(i)])))
        row['group_id'] = 'group_' + hashlib.sha256(key.encode()).hexdigest()[:16]
    if args.preassigned_splits:
        # Check before removing duplicate rows: otherwise an exact duplicate
        # crossing roles could disappear and hide a bad prescribed split.
        check_splits(included, labels)
    # Retain one copy of exact pixels; record excluded rows and provenance.
    deduplicated, seen = [], set()
    for row in included:
        if row['pixel_sha256'] in seen:
            excluded.append(dict(row, exclusion_reason='Exact decoded-pixel duplicate'))
        else:
            deduplicated.append(row)
            seen.add(row['pixel_sha256'])
    comparison = None
    if args.external_against:
        prior = external(args.external_against)
        prior_audit, prior_rows = verify_dataset(prior)
        overlap = []
        for new in deduplicated:
            for old in prior_rows:
                distance = (int(new['phash'], 16) ^ int(old['phash'], 16)).bit_count()
                if (new['sha256'] == old['sha256'] or new['pixel_sha256'] == old['pixel_sha256']
                        or new['original_group_id'] == old['original_group_id'] or distance <= args.phash_distance):
                    overlap.append({'new': new['filepath'], 'old': old['filepath'], 'phash_distance': distance})
        if overlap:
            raise ValueError(f'External set has seed-overlap candidates; review before inference: {overlap}')
        rows = [dict(r, split='external_challenge') for r in deduplicated]
        comparison = {'dataset': str(prior), 'dataset_audit_sha256': sha256(prior / 'dataset.json'),
                      'seed_images_compared': len(prior_rows), 'overlap_candidates': 0,
                      'method': 'sha256, decoded pixels, declared groups, pHash <= configured distance; manual review still required'}
        summary = {'external_challenge': {'images': len(rows), 'groups': len({r['group_id'] for r in rows}),
                   'labels': {label: sum(r['label'] == label for r in rows) for label in labels}}}
    elif args.preassigned_splits:
        rows = deduplicated
        if any(r.get('split') not in ('train', 'validation', 'holdout') for r in rows):
            raise ValueError('Preassigned rows require split=train|validation|holdout')
        check_splits(rows, labels)
        summary = split_summary(rows)
    else:
        rows = group_split(deduplicated, labels, args.seed)
        check_splits(rows, labels)
        summary = split_summary(rows)
    freshness = []
    if args.prior_dataset:
        if not args.preassigned_splits:
            raise ValueError('Freshness checks require preassigned splits to avoid rerolling consumed data')
        for prior_path in args.prior_dataset:
            prior_path = external(prior_path)
            prior_audit = read_json(prior_path / 'dataset.json')
            for name, digest in prior_audit['files_sha256'].items():
                if sha256(prior_path / name) != digest:
                    raise ValueError(f'Prior dataset changed: {prior_path / name}')
            prior_rows = read_csv(prior_path / 'splits.csv')
            for new in rows:
                if new['split'] != 'holdout':
                    continue
                for old in prior_rows:
                    distance = (int(new['phash'], 16) ^ int(old['phash'], 16)).bit_count()
                    if (new['sha256'] == old['sha256'] or new['pixel_sha256'] == old['pixel_sha256'] or
                            new['original_group_id'] == old['original_group_id'] or distance <= args.phash_distance):
                        raise ValueError(f'Fresh holdout overlaps prior exposed data: {new["filepath"]} versus {old["filepath"]}, pHash distance {distance}')
            freshness.append({'dataset': str(prior_path), 'audit_sha256': sha256(prior_path / 'dataset.json'),
                              'images_checked': len(prior_rows), 'fresh_holdout_overlap_candidates': 0,
                              'usage_in_this_iteration': 'consumed/exposed prior data is development-only; original immutable audits retained'})
    out.mkdir(parents=True)
    shutil.copy2(manifest, out / 'input_manifest.csv')
    shutil.copy2(provenance_path, out / 'input_provenance.json')
    save_csv(out / 'manifest.csv', [{k: v for k, v in row.items() if k != 'split'} for row in rows])
    save_csv(out / 'splits.csv', rows)
    save_csv(out / 'excluded.csv', excluded, None if excluded else REQUIRED + ['exclusion_reason'])
    save_json(out / 'duplicate_merges.json', merges)
    evidence_dir = out / 'license_evidence'
    evidence_dir.mkdir()
    for number, source in enumerate(audited_sources.values()):
        original = Path(source['license_evidence_path'])
        destination = evidence_dir / f'{number:04d}_{original.name}'
        shutil.copy2(original, destination)
        source['snapshot_license_evidence'] = destination.relative_to(out).as_posix()
    save_json(out / 'provenance.json', dict(provenance, sources=audited_sources))
    files = {p.relative_to(out).as_posix(): sha256(p) for p in sorted(out.rglob('*')) if p.is_file()}
    audit = {'dataset_id': args.dataset_id, 'created_at_utc': utcnow(), 'seed': args.seed,
             'labels': labels, 'role': 'external_challenge' if comparison else 'training_splits',
             'split_fractions': None if comparison or args.preassigned_splits else [0.6, 0.2, 0.2], 'split_search_trials': 0 if comparison or args.preassigned_splits else 4096,
             'split_algorithm': 'external all-evaluation, no fit or split search' if comparison else ('researcher preassigned group splits; no reroll' if args.preassigned_splits else 'group-only seeded class-count allocation; no model outcomes'),
             'fresh_holdout_checks': freshness,
             'phash_max_distance': args.phash_distance, 'summary': summary, 'external_overlap_check': comparison,
             'noncommercial_sources_present': any('-NC-' in r['license'] for r in rows),
             'files_sha256': files,
             'limitations': ['Device identities depend on manual review; pHash is a supplementary conservative guard, not proof of independence.',
                            'No crop/augmentation before splitting; public-data source/background confounds remain possible.',
                            'Publisher license claims are recorded, not independently established chain of title.']}
    save_json(out / 'dataset.json', audit)
    print(json.dumps({'prepared': str(out), 'summary': audit['summary']}, indent=2))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--manifest', required=True)
    parser.add_argument('--provenance', required=True)
    parser.add_argument('--dataset-id', required=True)
    parser.add_argument('--seed', type=int, default=20261106)
    parser.add_argument('--phash-distance', type=int, choices=range(0, 17), default=6)
    parser.add_argument('--allow-noncommercial', action='store_true')
    parser.add_argument('--external-against', help='Freeze all reviewed rows for external evaluation only; reject overlap with this prepared seed dataset')
    parser.add_argument('--preassigned-splits', action='store_true', help='Preserve reviewed split column; fail if duplicates/groups cross roles')
    parser.add_argument('--prior-dataset', action='append', default=[], help='Prepared previously exposed data forbidden from a new fresh holdout; repeat for each dataset')
    prepare(parser.parse_args())


if __name__ == '__main__':
    main()
