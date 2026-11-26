import unittest
from unittest.mock import Mock, patch

import cv2
import numpy as np

from item_recognition import ItemRecognizer


class ItemRecognitionTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.recognizer = ItemRecognizer()

    def test_unreadable_photo_is_an_error(self):
        for invalid in (
            b"not an image",
            b"\xff\xd8\xfftruncated",
            b"\xff\xd8\xff" + bytes(256 * 1024),
        ):
            with self.assertRaises(ValueError):
                self.recognizer.predict_jpeg(invalid)

    def test_blank_dark_and_light_trays_abstain(self):
        for gray in (0, 100, 255):
            image = np.full((240, 320, 3), gray, dtype=np.uint8)
            ok, encoded = cv2.imencode(".jpg", image)
            self.assertTrue(ok)
            self.assertEqual(
                self.recognizer.predict_jpeg(encoded.tobytes()),
                {"model_version": "bin_item_v2", "label": "unknown", "confidence": 0.0},
            )

    def test_noisy_frame_returns_finite_wire_result(self):
        rng = np.random.default_rng(627)
        image = rng.integers(0, 255, (240, 320, 3), dtype=np.uint8)
        _, encoded = cv2.imencode(".jpg", image)
        result = self.recognizer.predict_jpeg(encoded.tobytes())
        self.assertEqual(set(result), {"label", "confidence", "model_version"})
        self.assertEqual(result["model_version"], "bin_item_v2")
        self.assertEqual(result["label"], "unknown")
        self.assertTrue(0 <= result["confidence"] <= 1)

    def test_focused_retry_requires_agreement_and_preserves_rejections(self):
        frame = np.tile(np.arange(320, dtype=np.uint8), (240, 1))
        frame = cv2.cvtColor(frame, cv2.COLOR_GRAY2BGR)
        _, encoded = cv2.imencode(".jpg", frame)
        focused = frame[40:140, 20:120]
        focus_item = Mock(return_value=focused)
        with patch.object(self.recognizer, "focus_item", focus_item):
            for first, second, label, expected_calls in (
                ((0, .65, False), (0, .85, True), "computer_mouse", 2),
                ((0, .65, False), (1, .86, True), "unknown", 2),
                ((0, .65, False), (0, .79, False), "unknown", 2),
                ((2, .80, False), (0, .90, True), "unknown", 1),
                ((0, .40, False), (0, .90, True), "unknown", 1),
                ((0, .85, True), (1, .91, True), "computer_mouse", 1),
            ):
                with self.subTest(first=first, second=second):
                    focus_item.reset_mock()
                    with patch.object(self.recognizer, "_score", side_effect=[first, second]) as score:
                        result = self.recognizer.predict_jpeg(encoded.tobytes())
                    self.assertEqual(result["label"], label)
                    self.assertEqual(score.call_count, expected_calls)
                    self.assertEqual(focus_item.call_count, expected_calls - 1)
                    if expected_calls == 2:
                        self.assertIs(score.call_args.args[0], focused)
                        self.assertEqual(result["confidence"], second[1] if label != "unknown" else first[1])


if __name__ == "__main__":
    unittest.main()
