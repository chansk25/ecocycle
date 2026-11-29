import unittest
from unittest.mock import Mock, patch

import cv2
import numpy as np

from item_recognition import ItemRecognizer, charger_object_crop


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

    def test_calibrated_empty_result_skips_item_classification(self):
        frame = np.tile(np.arange(320, dtype=np.uint8), (240, 1))
        _, encoded = cv2.imencode(".jpg", frame)
        with patch.object(self.recognizer, "inspect_tray", return_value="empty"), \
                patch.object(self.recognizer, "_score") as score:
            self.assertEqual(self.recognizer.predict_jpeg(encoded.tobytes()),
                             {"model_version": "bin_item_v2", "label": "empty_tray", "confidence": 0.0})
            score.assert_not_called()

    def test_visible_item_without_a_match_is_distinct_from_an_unclear_frame(self):
        frame = np.tile(np.arange(320, dtype=np.uint8), (240, 1))
        _, encoded = cv2.imencode(".jpg", frame)
        with patch.object(self.recognizer, "inspect_tray", return_value="occupied"), \
                patch.object(self.recognizer, "_score") as score:
            score.return_value = ("other", 0.93, False)
            self.assertEqual(self.recognizer.predict_jpeg(encoded.tobytes()),
                             {"model_version": "bin_item_v2", "label": "unverified_item", "confidence": 0.0})
            score.return_value = ("phone_charger", 0.88, True)
            self.assertEqual(self.recognizer.predict_jpeg(encoded.tobytes())["label"], "phone_charger")
        with patch.object(self.recognizer, "inspect_tray", return_value="uncertain"), \
                patch.object(self.recognizer, "_score", return_value=("other", 0.93, False)):
            self.assertEqual(self.recognizer.predict_jpeg(encoded.tobytes())["label"], "unknown")

    def test_focused_retry_requires_agreement_and_preserves_rejections(self):
        frame = np.tile(np.arange(320, dtype=np.uint8), (240, 1))
        frame = cv2.cvtColor(frame, cv2.COLOR_GRAY2BGR)
        _, encoded = cv2.imencode(".jpg", frame)
        focused = frame[40:140, 20:120]
        focus_item = Mock(return_value=focused)
        with patch.object(self.recognizer, "focus_item", focus_item):
            for first, second, label, expected_calls in (
                (("computer_mouse", .65, False), ("computer_mouse", .85, True), "computer_mouse", 2),
                (("computer_mouse", .65, False), ("phone_charger", .86, True), "unknown", 2),
                (("computer_mouse", .65, False), ("computer_mouse", .79, False), "unknown", 2),
                (("computer_mouse", .65, False), ("unverified_item", 0, False), "unverified_item", 2),
                (("other", .80, False), ("computer_mouse", .90, True), "unknown", 1),
                (("computer_mouse", .40, False), ("computer_mouse", .90, True), "unknown", 1),
                (("computer_mouse", .85, True), ("phone_charger", .91, True), "computer_mouse", 1),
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

    def test_diagonal_charger_body_can_be_cropped(self):
        frame = np.full((240, 320, 3), 80, dtype=np.uint8)
        body = cv2.boxPoints(((160, 120), (58, 120), 39)).astype(np.int32)
        cv2.fillConvexPoly(frame, body, (235, 235, 235))
        _, _, width, height = cv2.boundingRect(body)
        self.assertLess(cv2.contourArea(body) / (width * height), .55)

        crop = charger_object_crop(frame)
        self.assertIsNotNone(crop)
        self.assertLess(crop.shape[1], frame.shape[1])
        self.assertEqual(np.count_nonzero(crop[:, :, 0] == 235),
                         np.count_nonzero(frame[:, :, 0] == 235))

    def test_charger_crop_requires_occupied_tray_and_matching_labels(self):
        r = self.recognizer
        frame = np.full((240, 320, 3), 95, dtype=np.uint8)
        cv2.rectangle(frame, (43, 50), (110, 153), (235, 235, 235), -1)
        _, encoded = cv2.imencode(".jpg", frame)
        photo = encoded.tobytes()
        charger_features = r.head["charger_crop_examples"][0]
        whole_frame = ("phone_charger", 0.68, False)
        for tray, frame_score, crop_score, expected_label, expected_calls in (
            ("occupied", whole_frame, ("phone_charger", 0.69, False), "phone_charger", 2),
            ("occupied", whole_frame, ("other", 0.90, False), "unverified_item", 2),
            ("uncertain", whole_frame, None, "unknown", 1),
            ("occupied", ("other", 0.80, False), None, "unverified_item", 1),
        ):
            with self.subTest(tray=tray, frame_score=frame_score, crop_score=crop_score):
                with (
                    patch.object(r, "inspect_tray", return_value=tray),
                    patch.object(r.features, "extract", return_value=charger_features),
                    patch.object(r, "_score", side_effect=[frame_score, crop_score]) as score,
                ):
                    self.assertEqual(r.predict_jpeg(photo)["label"], expected_label)
                    self.assertEqual(score.call_count, expected_calls)

    def test_earbud_case_that_looks_like_mouse_is_not_accepted(self):
        r = self.recognizer
        frame = np.tile(np.arange(320, dtype=np.uint8), (240, 1))
        _, encoded = cv2.imencode(".jpg", frame)
        case_features = r.head["earbud_case_examples"][0]
        base_metadata = r.metadata.copy()
        del base_metadata["earbud_case_minimum_similarity"]

        with patch.object(r.features, "extract", return_value=case_features):
            with patch.object(r, "metadata", base_metadata):
                label, _, accepted = r._score(frame)
                self.assertEqual(label, "computer_mouse")
                self.assertTrue(accepted)
            with patch.object(r, "inspect_tray", return_value="uncertain"), \
                    patch.object(r, "focus_item") as focus:
                result = r.predict_jpeg(encoded.tobytes())
                self.assertEqual(result["label"], "unverified_item")
                with patch("item_recognition.supervised_scores", return_value=np.array([-5, -5, 5])):
                    result = r.predict_jpeg(encoded.tobytes())
                    self.assertEqual(result["label"], "unverified_item")
                focus.assert_not_called()

    def test_earbud_case_can_match_with_less_of_the_tray_rim(self):
        r = self.recognizer
        frame = np.tile(np.arange(320, dtype=np.uint8), (240, 1))
        _, encoded = cv2.imencode(".jpg", frame)
        case_features = r.head["earbud_case_examples"][0]
        with patch.object(r.features, "extract", side_effect=[.92 * case_features, case_features]) as extract:
            result = r.predict_jpeg(encoded.tobytes())
        self.assertEqual(result["label"], "unverified_item")
        self.assertEqual(extract.call_args.args[0].shape[:2], (226, 300))

    def test_earbud_case_can_match_without_the_tray_background(self):
        r = self.recognizer
        frame = np.full((240, 320, 3), 155, dtype=np.uint8)
        cv2.ellipse(frame, (135, 124), (32, 37), 0, 0, 360, (30, 30, 30), -1)
        _, encoded = cv2.imencode(".jpg", frame)
        case_features = r.head["earbud_case_crop_examples"][0]
        unrelated = np.zeros_like(case_features)
        with patch.object(
            r.features, "extract", side_effect=[unrelated, unrelated, case_features]
        ) as extract:
            result = r.predict_jpeg(encoded.tobytes())
        self.assertEqual(result["label"], "unverified_item")
        cropped = extract.call_args.args[0]
        self.assertLess(cropped.shape[0], frame.shape[0] // 2)
        self.assertLess(cropped.shape[1], frame.shape[1] // 2)


if __name__ == "__main__":
    unittest.main()
