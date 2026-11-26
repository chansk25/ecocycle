import tempfile
import unittest
import base64
from pathlib import Path
from unittest.mock import Mock, call, patch

import cv2
import numpy as np

from hardware import jpeg_base64
from tray_check import TrayCheck, calibrate, decode


class EmptyTrayTests(unittest.TestCase):
    def setUp(self):
        # Static printed tray surface and rim, unrelated to the recognition model.
        rng = np.random.default_rng(35)
        gray = rng.normal(157, 10, (300, 400)).clip(0, 255).astype(np.uint8)
        self.surface = cv2.cvtColor(gray, cv2.COLOR_GRAY2BGR)
        cv2.rectangle(self.surface, (40, 34), (360, 266), (100, 108, 115), 6)
        self.surface[14:22, 15:55] = 83
        self.before = self.surface.copy()
        cv2.ellipse(self.before, (196, 160), (30, 40), 12, 0, 360, (58, 38, 36), -1)
        self.before_photo = jpeg_base64(self.before)
        self.empty_photo = jpeg_base64(self.surface)
        self.roi = (0.08, 0.08, 0.92, 0.92)
        self.check = TrayCheck(decode(self.empty_photo), self.roi)

    def test_clear_only_if_foreground_was_present_and_after_matches_whole_tray(self):
        self.assertEqual(self.check.classify(self.before_photo, self.empty_photo), "empty")
        self.assertEqual(self.check.classify(self.empty_photo, self.empty_photo), "uncertain")
        self.assertEqual(self.check.classify(None, self.empty_photo), "uncertain")
        after = self.surface.copy()
        cv2.ellipse(after, (250, 160), (20, 33), -20, 0, 360, (55, 40, 45), -1)
        self.assertEqual(self.check.classify(self.before_photo, jpeg_base64(after)), "occupied")
        stuck = cv2.add(self.before, (2, 1, 2, 0))
        self.assertEqual(self.check.classify(self.before_photo, jpeg_base64(stuck)), "occupied")

    def test_exposure_blur_moved_background_and_obscured_lens_fail_closed(self):
        changes = (self.surface//2, cv2.GaussianBlur(self.surface, (15, 15), 5),
                   np.roll(self.surface, 26, axis=0), np.full_like(self.surface, 105))
        for after in changes:
            self.assertNotEqual(self.check.classify(self.before_photo, jpeg_base64(after)), "empty")
        bad_before = self.surface.copy()
        bad_before[:40, 15:70] = 0
        self.assertEqual(self.check.classify(jpeg_base64(bad_before), self.empty_photo), "uncertain")
        covered = self.surface.copy()
        covered[95:211, 140:268] = (96, 134, 171)
        self.assertNotEqual(self.check.classify(self.before_photo, jpeg_base64(covered)), "empty")

    def test_focus_item_retains_the_foreground_at_each_side(self):
        for center in ((83, 150), (317, 150), (200, 70), (200, 230)):
            with self.subTest(center=center):
                frame = self.surface.copy()
                cv2.ellipse(frame, center, (22, 29), 0, 0, 360, (43, 43, 43), -1)
                crop = self.check.focus_item(decode(jpeg_base64(frame)))
                self.assertIsNotNone(crop)
                self.assertLess(crop.shape[0] * crop.shape[1], 0.25 * frame.shape[0] * frame.shape[1])
                y, x = np.where(crop[:, :, 0] < 65)
                self.assertGreater(len(x), 1600)
                self.assertGreater(x.min(), 0)
                self.assertGreater(y.min(), 0)
                self.assertLess(x.max(), crop.shape[1] - 1)
                self.assertLess(y.max(), crop.shape[0] - 1)

    def test_focus_item_skips_empty_multiple_and_clipped_objects(self):
        self.assertIsNone(self.check.focus_item(decode(self.empty_photo)))
        multiple = self.before.copy()
        cv2.ellipse(multiple, (305, 170), (17, 22), 0, 0, 360, (43, 43, 43), -1)
        self.assertIsNone(self.check.focus_item(decode(jpeg_base64(multiple))))
        clipped = self.surface.copy()
        cv2.ellipse(clipped, (31, 160), (15, 22), 0, 0, 360, (43, 43, 43), -1)
        self.assertIsNone(self.check.focus_item(decode(jpeg_base64(clipped))))

    def test_reviewed_desk_reference_remains_local_and_does_not_open_a_camera(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "saved.npz"
            source = Path(directory) / "confirmed.jpg"
            source.write_bytes(base64.b64decode(self.empty_photo))
            with patch("tray_check.reference_path", return_value=path), patch("tray_check.capture_inner") as camera:
                calibrate({"inner": 0}, self.roi, source, "desk")
                camera.assert_not_called()
            self.assertEqual(TrayCheck.load(path, 0).site, "desk")

    def test_reference_install_rechecks_stability_and_uses_only_configured_camera(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "reference.npz"
            cfg = {"inner": 2}
            board = Mock()
            with patch("tray_check.reference_path", return_value=path), patch("tray_check.capture_inner",
                    side_effect=[self.empty_photo, self.empty_photo]) as capture:
                calibrate(cfg, self.roi, board=board)
                self.assertEqual(capture.call_count, 2)
                self.assertEqual(capture.call_args.args, (2,))
                self.assertEqual(board.set_tray_light.call_args_list, [call(True), call(False)] * 2)
            self.assertEqual(TrayCheck.load(path, 2).classify(self.before_photo, self.empty_photo), "empty")
            with self.assertRaises(ValueError):
                TrayCheck.load(path, 0)
            saved = path.read_bytes()
            with patch("tray_check.reference_path", return_value=path), patch("tray_check.capture_inner",
                    side_effect=[self.empty_photo, self.before_photo]), self.assertRaises(ValueError):
                calibrate(cfg, self.roi)
            self.assertEqual(path.read_bytes(), saved)
