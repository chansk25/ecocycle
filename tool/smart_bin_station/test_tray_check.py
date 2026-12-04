import tempfile
import unittest
import base64
from pathlib import Path
from unittest.mock import Mock, call, patch

import cv2
import numpy as np

from hardware import jpeg_base64
from tray_check import MAX_SAVED_VIEWS, TrayCheck, calibrate, decode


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

    def test_initial_empty_check_aligns_small_shifts_and_exposure_changes(self):
        height, width = self.surface.shape[:2]

        def shifted(frame, dx, dy, angle):
            transform = cv2.getRotationMatrix2D((width / 2, height / 2), angle, 1)
            transform[:, 2] += (dx, dy)
            shifted_frame = cv2.warpAffine(frame, transform, (width, height), borderMode=cv2.BORDER_REPLICATE)
            return decode(jpeg_base64(cv2.add(shifted_frame, (7, 7, 7, 0))))

        for movement in ((5, -3, 0), (4, 2, 1.5)):
            with self.subTest(movement=movement):
                empty = shifted(self.surface, *movement)
                self.assertFalse(self.check.looks_clear(self.check.compare(empty)))
                self.assertEqual(self.check.inspect(empty), "empty")
                self.assertEqual(self.check.inspect(shifted(self.before, *movement)), "occupied")
                phone = self.surface.copy()
                cv2.rectangle(phone, (57, 90), (110, 199), (45, 50, 58), -1)
                self.assertEqual(self.check.inspect(shifted(phone, *movement)), "occupied")

        self.assertEqual(self.check.inspect(shifted(self.surface, 18, 0, 0)), "uncertain")
        self.assertEqual(self.check.inspect(shifted(self.surface, 0, 0, 5)), "uncertain")
        self.assertEqual(self.check.inspect(shifted(self.surface // 6, 4, 2, 1.5)), "uncertain")

    def test_empty_scan_tolerates_soft_rim_lighting_but_still_checks_for_items(self):
        rows, cols = self.check.area
        y, x = np.indices(self.surface.shape[:2])
        light = (-18 + 18 * np.exp(-((y - rows.start) / 6) ** 2)
                 + 18 * np.exp(-((x - cols.start) / 6) ** 2))

        def under_changed_light(frame):
            return decode(jpeg_base64(np.clip(frame + light[:, :, None], 0, 255).astype(np.uint8)))

        empty = under_changed_light(self.surface)
        self.assertFalse(self.check.looks_clear(self.check.compare(empty)))
        self.assertEqual(self.check.inspect(empty), "empty")
        self.assertEqual(self.check.inspect(under_changed_light(self.before)), "occupied")

        cable_at_rim = self.surface.copy()
        cv2.line(cable_at_rim, (cols.start + 6, 82), (cols.start + 6, 207), (25, 25, 25), 7)
        self.assertNotEqual(self.check.inspect(under_changed_light(cable_at_rim)), "empty")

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

    def test_empty_tray_with_uneven_illumination(self):
        y, x = np.indices(self.surface.shape[:2])
        light = 8 + 30 * np.exp(-(((x - 210) / 105) ** 2 + ((y - 150) / 100) ** 2))

        def brighten(image):
            shifted = np.clip(image + light[:, :, None], 0, 255).astype(np.uint8)
            return decode(jpeg_base64(shifted))

        empty = brighten(self.surface)
        aligned, _ = self.check._align_tray_frame(empty)
        brightness_changes = self.check._foreground_under_changed_light(aligned)
        self.assertTrue(self.check.has_visible_item(brightness_changes))

        # A dark item can have little color contrast, so the sharp boundaries
        # must still keep it from being called empty, even near the rim.
        color_changes = np.zeros(self.surface[self.check.area].shape[:2], dtype=np.uint8)
        _, cols = self.check.area
        cable = self.surface.copy()
        cv2.line(cable, (cols.start + 6, 82), (cols.start + 6, 207), (25, 25, 25), 7)
        align = self.check._align_tray_frame

        def borderline_alignment(frame):
            aligned, score = align(frame)
            return aligned, min(score, 0.935)

        with (
            patch.object(self.check, '_align_tray_frame', side_effect=borderline_alignment),
            patch.object(
                self.check, '_color_foreground_with_local_rim_match', return_value=color_changes
            ),
        ):
            self.assertEqual(self.check.inspect(empty), 'empty')
            self.assertEqual(self.check.inspect(brighten(self.before)), 'occupied')
            self.assertNotEqual(self.check.inspect(brighten(cable)), 'empty')

    def test_empty_reference_match_wins_over_brightness_only_difference(self):
        y, x = np.indices(self.surface.shape[:2])
        light = 8 + 30 * np.exp(-(((x - 210) / 105) ** 2 + ((y - 150) / 100) ** 2))

        def brighten(image):
            shifted = np.clip(image + light[:, :, None], 0, 255).astype(np.uint8)
            return decode(jpeg_base64(shifted))

        empty = brighten(self.surface)
        self.assertEqual(self.check.inspect(empty), "occupied")
        self.check.previous_views = (TrayCheck(empty, self.roi),)
        self.assertEqual(self.check.inspect(empty), "empty")
        self.assertEqual(self.check.inspect(brighten(self.before)), "occupied")

    def test_weaker_rim_match_requires_color_evidence_to_confirm_an_item(self):
        def inspect_with_weaker_match(frame):
            with patch.object(self.check, '_align_tray_frame', return_value=(frame, 0.76)):
                return self.check.inspect(frame)

        shadow = self.surface.copy()
        cv2.rectangle(shadow, (130, 85), (280, 215), (84, 84, 84), -1)
        self.assertEqual(inspect_with_weaker_match(shadow), 'uncertain')

        package = self.surface.copy()
        cv2.rectangle(package, (130, 85), (280, 215), (190, 130, 65), -1)
        self.assertEqual(inspect_with_weaker_match(package), 'occupied')

    def test_local_rim_match_detects_package_under_uneven_lighting(self):
        surface = self.surface.copy()
        for x, y in ((28, 28), (342, 28), (28, 241), (342, 241)):
            cv2.rectangle(surface, (x, y), (x + 19, y + 21), (51, 51, 51), -1)
            cv2.circle(surface, (x + 12, y + 6), 5, (230, 230, 230), -1)
        check = TrayCheck(surface, (.23, .23, .77, .77))
        width = surface.shape[1]
        shade = np.linspace(.46, .92, width)[None, :, None]

        def dimmed(frame, dx=3):
            frame = (frame * shade).astype(np.uint8)
            return cv2.warpAffine(frame, np.float32([[1, 0, dx], [0, 1, 2]]),
                                  surface.shape[1::-1], borderMode=cv2.BORDER_REPLICATE)

        package = surface.copy()
        cv2.rectangle(package, (128, 100), (230, 203), (238, 90, 25), -1)
        empty_foreground = check._color_foreground_with_local_rim_match(dimmed(surface))
        self.assertIsNotNone(empty_foreground)
        self.assertFalse(check.has_visible_item(empty_foreground))
        self.assertIsNone(check._align_tray_frame(dimmed(package)))
        self.assertEqual(check.inspect(dimmed(package)), 'occupied')
        self.assertEqual(check.inspect(dimmed(package, dx=22)), 'uncertain')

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
            ambient = cv2.subtract(self.surface, (35, 35, 35, 0))
            ambient_photo = jpeg_base64(ambient)
            with patch("tray_check.reference_path", return_value=path), patch("tray_check.capture_inner",
                    side_effect=[self.empty_photo, self.empty_photo, ambient_photo, ambient_photo]) as capture:
                calibrate(cfg, self.roi, board=board)
                self.assertEqual(capture.call_count, 4)
                self.assertEqual(capture.call_args.args, (2,))
                self.assertEqual(board.set_tray_light.call_args_list,
                                 [call(True), call(False)] * 2 + [call(False), call(False)])
            check = TrayCheck.load(path, 2)
            self.assertEqual(check.classify(self.before_photo, self.empty_photo), "empty")
            self.assertEqual(check.inspect(decode(self.empty_photo)), "empty")
            self.assertEqual(self.check.inspect(decode(ambient_photo)), "uncertain")
            self.assertEqual(check.inspect(decode(ambient_photo)), "empty")
            cv2.rectangle(ambient, (155, 100), (229, 211), (29, 31, 34), -1)
            self.assertEqual(check.inspect(decode(jpeg_base64(ambient))), "occupied")
            self.assertEqual(check.inspect(np.zeros_like(ambient)), "uncertain")
            with self.assertRaises(ValueError):
                TrayCheck.load(path, 0)
            saved = path.read_bytes()
            with patch("tray_check.reference_path", return_value=path), patch("tray_check.capture_inner",
                    side_effect=[self.empty_photo, self.before_photo]), self.assertRaises(ValueError):
                calibrate(cfg, self.roi)
            self.assertEqual(path.read_bytes(), saved)

    def test_led_off_only_reuses_saved_framing_and_preserves_the_led_on_reference(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "reference.npz"
            led_on = decode(self.empty_photo)
            np.savez_compressed(path, reference=led_on, roi=self.roi, camera=2, version=1, site="installed")
            led_off = jpeg_base64(cv2.subtract(self.surface, (35, 35, 35, 0)))
            board = Mock()
            with patch("tray_check.reference_path", return_value=path), \
                    patch("tray_check.capture_inner", side_effect=[led_off, led_off]), \
                    patch("tray_check.cv2.selectROI") as selection:
                calibrate({"inner": 2}, board=board, ambient_only=True)
                selection.assert_not_called()
            self.assertEqual(board.set_tray_light.call_args_list, [call(False), call(False)])
            with np.load(path, allow_pickle=False) as saved:
                np.testing.assert_array_equal(saved["reference"], led_on)
                np.testing.assert_array_equal(saved["ambient_reference"], decode(led_off))

            previous = path.read_bytes()
            dark = jpeg_base64(np.zeros_like(self.surface))
            with patch("tray_check.reference_path", return_value=path), \
                    patch("tray_check.capture_inner", return_value=dark), \
                    self.assertRaisesRegex(ValueError, "too dark"):
                calibrate({"inner": 2}, board=board, ambient_only=True)
            self.assertEqual(path.read_bytes(), previous)

    def test_keeps_calibrations_with_different_tray_framing(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "reference.npz"
            np.savez_compressed(path, reference=decode(self.empty_photo),
                                roi=self.roi, camera=2, version=1, site="installed")
            moved_empty = jpeg_base64(np.roll(self.surface, 26, axis=1))
            moved_item = jpeg_base64(np.roll(self.before, 26, axis=1))
            shift = 26 / self.surface.shape[1]
            moved_roi = (self.roi[0] + shift, self.roi[1], self.roi[2] + shift, self.roi[3])
            with patch("tray_check.reference_path", return_value=path), \
                    patch("tray_check.capture_inner", return_value=moved_empty):
                calibrate({"inner": 2}, moved_roi)

            check = TrayCheck.load(path, 2)
            self.assertEqual(len(check.previous_views), 1)
            self.assertNotEqual(check.area, check.previous_views[0].area)
            self.assertIsNone(check.compare(decode(self.empty_photo)))
            for item, empty in ((self.before_photo, self.empty_photo), (moved_item, moved_empty)):
                self.assertEqual(check.inspect(decode(empty)), "empty")
                self.assertEqual(check.inspect(decode(item)), "occupied")
                self.assertIsNotNone(check.focus_item(decode(item)))
                self.assertEqual(check.classify(item, empty), "empty")
            self.assertEqual(check.classify(self.before_photo, moved_empty), "uncertain")

    def test_saves_only_the_most_recent_distinct_calibrations(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "reference.npz"
            photos = [jpeg_base64(cv2.add(self.surface, (i, i, i, 0)))
                      for i in range(MAX_SAVED_VIEWS + 2)]
            with patch("tray_check.reference_path", return_value=path), \
                    patch("tray_check.capture_inner", side_effect=[photo for photo in photos for _ in range(2)]
                          + [photos[-1]] * 2):
                for _ in range(len(photos) + 1):
                    calibrate({"inner": 2}, self.roi)
            check = TrayCheck.load(path, 2)
            self.assertEqual(len(check.previous_views), MAX_SAVED_VIEWS - 1)
            for view, photo in zip((check, *check.previous_views), reversed(photos)):
                np.testing.assert_array_equal(view.reference, decode(photo))
