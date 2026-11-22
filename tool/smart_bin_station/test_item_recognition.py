import unittest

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


if __name__ == "__main__":
    unittest.main()
