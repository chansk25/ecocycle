"""Download the exact Windows CPython 3.12 TF wheel; verify official PyPI SHA256.

No installer is started here. Partial downloads resume only against the same
PyPI digest; an ignored Range response restarts the file instead of appending.
"""
import hashlib
import json
import time
import urllib.request
from pathlib import Path

ROOT = Path('F:/StudioProjects1/EcoCycle_AI/screen_damage')


def main():
    dest = ROOT / '.wheels'
    dest.mkdir(parents=True, exist_ok=True)
    with urllib.request.urlopen('https://pypi.org/pypi/tensorflow/2.20.0/json', timeout=30) as r:
        metadata = json.load(r)
    record = next(x for x in metadata['urls'] if x['filename'] == 'tensorflow-2.20.0-cp312-cp312-win_amd64.whl')
    target = dest / record['filename']
    evidence = dest / (record['filename'] + '.pypi.json')
    evidence.write_text(json.dumps(record, indent=2), encoding='utf-8')
    partial = target.with_suffix('.whl.part')
    if not target.exists():
        for attempt in range(12):
            offset = partial.stat().st_size if partial.exists() else 0
            if offset == record['size']:
                break
            try:
                req = urllib.request.Request(record['url'], headers={'Range': f'bytes={offset}-', 'User-Agent': 'EcoCycle-research/1.0'})
                with urllib.request.urlopen(req, timeout=30) as r:
                    mode = 'ab' if offset and r.status == 206 else 'wb'
                    with partial.open(mode) as out:
                        last = time.monotonic()
                        while chunk := r.read(1024 * 1024):
                            out.write(chunk)
                            if time.monotonic() - last >= 10:
                                print(f'{out.tell()}/{record["size"]} bytes', flush=True)
                                last = time.monotonic()
                break
            except (OSError, TimeoutError) as exc:
                print(f'Attempt {attempt + 1}: {exc}', flush=True)
        if not partial.exists() or partial.stat().st_size != record['size']:
            raise RuntimeError('Download incomplete; rerun to resume')
        digest = hashlib.file_digest(partial.open('rb'), 'sha256').hexdigest()
        if digest != record['digests']['sha256']:
            raise RuntimeError('PyPI SHA256 mismatch; do not install this partial file')
        partial.replace(target)
    with target.open('rb') as f:
        digest = hashlib.file_digest(f, 'sha256').hexdigest()
    if digest != record['digests']['sha256']:
        raise RuntimeError('Existing wheel SHA256 mismatch')
    print(json.dumps({'wheel': str(target), 'sha256': digest, 'verified': True}), flush=True)


if __name__ == '__main__':
    main()
