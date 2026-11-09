"""Normalize frozen research metadata without inventing timestamp precision.

Keep the original JSON/hash; derive date-only retrieval from an explicit version
date. For public-domain records only, use the recorded Commons description URL
when saved API evidence explicitly says Public domain and has no license URL.
"""
import argparse
import re
import sys

sys.dont_write_bytecode = True
from ai_common import external, read_json, save_json, sha256, utcnow


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--input', required=True)
    p.add_argument('--output', required=True)
    args = p.parse_args()
    original, output = external(args.input), external(args.output)
    if output.exists():
        raise ValueError('Refusing to overwrite a normalized provenance snapshot')
    document = read_json(original)
    changes = []
    if not document['review'].get('completed_at_utc'):
        if 'frozen' not in document.get('version', '') or not document.get('created_at_utc'):
            raise ValueError('No explicit frozen review timestamp evidence')
        document['review']['completed_at_utc'] = document['created_at_utc']
        changes.append({'field': 'review.completed_at_utc', 'basis': 'Original frozen provenance.created_at_utc'})
    for key, source in document['sources'].items():
        if not source.get('retrieved_at_utc') and not source.get('retrieved_date_utc'):
            match = re.search(r'retrieved\s+(\d{4}-\d{2}-\d{2})', source.get('version', ''), re.I)
            if not match:
                raise ValueError(f'No explicit retrieval-date evidence for {key}')
            source['retrieved_date_utc'] = match.group(1)
            source['retrieval_precision'] = 'day; exact request timestamp was not recorded'
            changes.append({'source': key, 'field': 'retrieved_date_utc', 'basis': source['version']})
        if not source.get('license_url'):
            evidence_path = external(original.parent / source['license_evidence_path'])
            evidence = read_json(evidence_path)
            info = evidence.get('info', {})
            name = info.get('extmetadata', {}).get('LicenseShortName', {}).get('value', '')
            url = info.get('descriptionurl', '')
            if source['license'] != 'Public-domain' or name != 'Public domain' or url != source['source_url']:
                raise ValueError(f'No verified public-domain source URL for {key}')
            source['license_url'] = url
            source['license_url_basis'] = 'Commons source page; saved API says Public domain, no standardized LicenseUrl supplied. This is not an assertion of CC0.'
            changes.append({'source': key, 'field': 'license_url', 'basis': str(evidence_path), 'evidence_sha256': sha256(evidence_path)})
    document['schema_normalization'] = {'original_path': str(original), 'original_sha256': sha256(original),
        'at_utc': utcnow(), 'changes': changes, 'images_labels_splits_changed': False}
    save_json(output, document)
    print(f'Normalized {len(changes)} metadata fields; original retained: {output}')


if __name__ == '__main__':
    main()
