"""Stage 2: side-by-side table from evaluate_v7.py's predictions."""
import json, sys
from pathlib import Path

ROOT = Path(__file__).parent
run = ROOT / (sys.argv[1] if len(sys.argv) > 1 else 'run_v7')
records = json.loads((run / 'predictions.json').read_text())
t = json.loads((run / 'screen_v7.json').read_text())['thresholds']


def new_label(r):
    crack, display, scratch = r['new']
    if crack >= t['cracked']:
        return 'cracked'
    if display >= t['display_fault']:
        return 'display_fault'
    if scratch >= t['scratches']:
        return 'scratches'
    return 'nothing flagged'


def auc(pos, neg):
    if not pos or not neg:
        return float('nan')
    wins = sum((p > n) + .5 * (p == n) for p in pos for n in neg)
    return wins / (len(pos) * len(neg))


lines = []


def row(title, rs, want):
    cur = sum(r['current'] == want for r in rs)
    new = sum(new_label(r) == want for r in rs)
    lines.append((title, len(rs), want, cur, new))
    print(f'{title:<40} n={len(rs):<4} flagged as {want:<14} current {cur:>3}   v7 {new:>3}')


test = [r for r in records if r['set'] == 'v7 test']
hand = [r for r in test if r['source'] == 'refined-mobile-tablet']
bench = [r for r in test if r['source'] != 'refined-mobile-tablet']
old = [r for r in records if r['set'] != 'v7 test']
print('thresholds', t)
print('\n-- handheld photos (Refined-mobile-tablet test split)')
row('cracked', [r for r in hand if r['crack']], 'cracked')
row('no crack, no display fault', [r for r in hand if not r['crack'] and not r['display']], 'cracked')
row('display fault only', [r for r in hand if r['display'] and not r['crack']], 'cracked')
row('display fault only', [r for r in hand if r['display'] and not r['crack']], 'display_fault')
row('no crack, no display fault', [r for r in hand if not r['crack'] and not r['display']], 'display_fault')
print('\n-- bench photos (Mobile Damage Diagnosis test split)')
row('scratch, no crack', [r for r in bench if r['scratch'] == 1 and not r['crack']], 'scratches')
row('scratch, no crack', [r for r in bench if r['scratch'] == 1 and not r['crack']], 'cracked')
row('crack', [r for r in bench if r['crack']], 'cracked')
row('neither', [r for r in bench if not r['crack'] and r['scratch'] != 1], 'cracked')
row('neither', [r for r in bench if not r['crack'] and r['scratch'] != 1], 'scratches')
print('\n-- earlier holdout (30 photos from other sources)')
row('cracked', [r for r in old if r['crack']], 'cracked')
row('no obvious crack', [r for r in old if r.get('clean')], 'cracked')
row('scratches', [r for r in old if r['scratch']], 'scratches')
row('scratches', [r for r in old if r['scratch']], 'cracked')
row('no obvious crack', [r for r in old if r.get('clean')], 'scratches')

print('\n-- ranking quality of v7 scores (1.0 = perfect, 0.5 = chance)')
print('handheld crack AUC', round(auc([r['new'][0] for r in hand if r['crack']], [r['new'][0] for r in hand if not r['crack']]), 3))
print('handheld display AUC', round(auc([r['new'][1] for r in hand if r['display']], [r['new'][1] for r in hand if not r['display']]), 3))
print('bench scratch AUC', round(auc([r['new'][2] for r in bench if r['scratch'] == 1], [r['new'][2] for r in bench if r['scratch'] != 1]), 3))
print('earlier holdout crack AUC', round(auc([r['new'][0] for r in old if r['crack']], [r['new'][0] for r in old if not r['crack']]), 3))
print('earlier holdout scratch AUC', round(auc([r['new'][2] for r in old if r['scratch']], [r['new'][2] for r in old if not r['scratch']]), 3))
(run / 'comparison.json').write_text(json.dumps(lines, indent=1))
