"""Synthetic unit checks for leakage/abstention logic, not training evidence."""
import sys
import json
import unittest

sys.dont_write_bytecode = True
import numpy as np
from ai_common import (LABELS, check_splits, choose_thresholds, decisions,
                       external, group_split, metrics)


class PipelineChecks(unittest.TestCase):
    def test_groups_never_cross_splits_and_seed_repeats(self):
        rows = [dict(group_id=f'device{g}', label=label, sha256=f'bytes{g}_{k}', pixel_sha256=f'pixels{g}_{k}')
                for g in range(12) for k, label in enumerate(LABELS)]
        first, second = group_split(rows, LABELS, trials=100), group_split(rows, LABELS, trials=100)
        self.assertEqual(first, second)
        check_splits(first, LABELS)
        # Adversarial cross-split identical pixels must be caught.
        a = next(r for r in first if r['split'] == 'train')
        b = next(r for r in first if r['split'] == 'holdout')
        b['pixel_sha256'] = a['pixel_sha256']
        with self.assertRaisesRegex(ValueError, 'leakage'):
            check_splits(first, LABELS)

    def test_insufficient_device_groups_rejected(self):
        with self.assertRaisesRegex(ValueError, 'three independent groups'):
            group_split([{'group_id': 'one_phone', 'label': x} for x in LABELS], LABELS)

    def test_threshold_minimum_support_and_precision(self):
        p = np.array([[0.95, 0.03, 0.02]] * 5 + [[0.05, 0.9, 0.05]] * 4)
        y = np.array([0] * 5 + [1] * 4)
        threshold, _ = choose_thresholds(y, p, LABELS)
        self.assertEqual(threshold['no_obvious_crack'], 0.95)
        self.assertGreater(threshold['cracked'], 1)
        y[0] = 1
        bad, _ = choose_thresholds(y, p, LABELS)
        self.assertGreater(bad['no_obvious_crack'], 1)

    def test_ood_disabled_classes_and_quality_abstain(self):
        p = np.array([[0.01, 0.01, 0.98], [1., 0., 0.], [0.01, 0.98, 0.01]])
        thresholds = dict(zip(LABELS, [1.01, 0.9, 0.9]))
        self.assertEqual(decisions(p, LABELS, thresholds), ['inconclusive', 'inconclusive', 'cracked'])
        m = metrics([2, 0, 1], p, LABELS, thresholds, ['', '', 'low_detail_variance'])
        self.assertEqual(m['advisory']['accepted'], 0)
        self.assertIsNone(m['advisory']['selective_accuracy'])
        self.assertEqual(m['advisory']['observed_not_screen_false_accept_rate'], 0.)
        json.dumps(m, allow_nan=False)  # Reports must be strict, portable JSON.

    def test_invalid_probability_or_external_path_rejected(self):
        with self.assertRaises(ValueError):
            decisions([[float('nan'), 0, 0]], LABELS, dict.fromkeys(LABELS, 0.9))
        with self.assertRaises(ValueError):
            external('F:/StudioProjects1/ecocycle/assets/models/example.tflite')

    def test_validation_invalid_constraint_can_raise_threshold(self):
        # Five true cracks are above an invalid photo; a lower threshold meets
        # precision yet falsely accepts the invalid photo. Choose the safer
        # feasible threshold on validation alone, without disabling all outputs.
        p = np.array([[0.01, 0.97, 0.02]] * 9 + [[0.01, 0.90, 0.09]])
        y = np.array([1] * 9 + [2])
        loose, _ = choose_thresholds(y, p, LABELS, max_invalid_alerts=None)
        strict, detail = choose_thresholds(y, p, LABELS, max_invalid_alerts=0)
        self.assertEqual(loose['cracked'], 0.90)
        self.assertEqual(strict['cracked'], 0.97)
        self.assertEqual(detail['cracked']['invalid_false_accepts'], 0)


if __name__ == '__main__':
    unittest.main()
