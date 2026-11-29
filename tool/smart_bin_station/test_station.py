"""Run without credentials, serial hardware or webcams: python -m unittest discover -s tool/smart_bin_station."""
import base64
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import sqlite3
import tempfile
import threading
import time
import unittest
import uuid
from unittest.mock import Mock, patch

from hardware import AlignmentView, Board, Cameras, FrontQrReader, HardwareError, wire_id
from station import API, Journal, QR, Refused, Station, Unavailable, fill_percent, parse_settings, station_lock, telemetry_loop, utc_iso


class FakeAPI:
    def __init__(self):
        self.log = []
        self.jobs = []
        self.rephoto_jobs = []
        self.mouse_receipt = {"ok": True}
        self.fail_next_result = False
        self.verify_response_lost = False
        self.declared_category = "computer_mouse"

    def post(self, action, **fields):
        self.log.append((action, fields))
        if action == "verify_intake":
            if self.verify_response_lost:
                raise Unavailable()
            return {"ok": True, "code": "verified", "actuate": True,
                    "declared_category": self.declared_category,
                    "qr_session_id": fields["qr_payload"].split(":")[3],
                    "evidence_deadline": utc_iso(time.time() + 300)}
        if action == "station_claim":
            return {"ok": True, "command": self.jobs.pop(0) if self.jobs else None}
        if action == "mouse_rephoto_claim":
            return {"ok": True, "command": self.rephoto_jobs.pop(0) if self.rephoto_jobs else None}
        if action in ("station_result", "mouse_drop_result", "mouse_rephoto_result") and self.fail_next_result:
            self.fail_next_result = False
            raise Unavailable()
        if action == "mouse_drop_result":
            return self.mouse_receipt
        return {"ok": True}


class FakeBoard:
    def __init__(self):
        self.commands = []
        self.qr_beeps = []
        self.lights = []
        self.intake_commands = []
        self.seal = None
        self.fail = None

    def intake_ready(self):
        return True

    def beep_verified_qr(self, sid):
        self.qr_beeps.append(sid)

    def move_intake(self, cid, action):
        self.intake_commands.append((cid, action))
        self.seal = cid if action == "CLOSE" else None
        if self.fail == action:
            raise HardwareError("Missing D33 acknowledgment")

    def intake_closed_for(self, cid):
        return self.seal == cid

    def tip_sealed_tray(self, cid):
        if not self.intake_closed_for(cid):
            raise HardwareError("No matching seal")
        return self.send("t")

    def set_tray_light(self, enabled):
        self.lights.append(enabled)

    def send(self, cmd):
        self.commands.append(cmd)
        if cmd == self.fail:
            raise HardwareError("lost ACK")
        return 1


class FakeCams:
    def __init__(self, qr):
        self.qr, self.shots = qr, 0

    def current_qr(self):
        return self.qr

    def capture(self):
        self.shots += 1
        return base64.b64encode(b"example image").decode()


class StationTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.path = Path(temp.name) / "state.db"
        self.journal = Journal(self.path)
        self.api, self.board = FakeAPI(), FakeBoard()
        self.sid = str(uuid.uuid4())
        self.cams = FakeCams("ecocycle:disposal:v1:" + self.sid + ":" + "a" * 64)
        self.recognizer = Mock()
        self.recognizer.predict_jpeg.return_value = {
            "model_version": "bin_item_v2", "label": "computer_mouse", "confidence": 0.98,
        }
        self.station = Station(self.journal, self.api, self.board, self.cams, threading.Event(),
                               dwell=0, recognizer=self.recognizer, settle=0)
        self.last_capture = None

    def queue(self, kind, expires=44):
        job = {"id": str(uuid.uuid4()), "kind": kind, "expires_at": utc_iso(time.time() + expires)}
        if kind == "capture":
            self.last_capture = job["id"]
        elif self.last_capture:
            job["capture_id"] = self.last_capture
        self.api.jobs.append(job)
        return job

    def capture_and_report(self):
        self.queue("capture")
        self.station.step()
        self.station.step()

    def test_automatic_tray_uses_the_claimed_category_and_the_local_capture(self):
        self.api.declared_category = None
        self.station.step()
        self.recognizer.predict_jpeg.return_value["label"] = "phone_charger"
        self.capture_and_report()
        for category in (None, "computer_mouse"):
            self.assertIsNone(self.journal.capture_proof(self.sid, self.last_capture, category))
        self.queue("open_tray")["detected_category"] = "phone_charger"
        self.station.step()
        self.station.step()
        self.assertEqual(self.board.commands, ["t", "b"])
        self.assertEqual(self.api.log[-1][0], "station_result")
        self.assertTrue(self.api.log[-1][1]["success"])

    def test_flow(self):
        self.station.step()
        self.assertEqual(self.board.commands, [])
        self.assertEqual(self.board.lights, [])
        capture = self.cams.capture
        def lit_capture():
            self.assertIs(self.board.lights[-1], True)
            return capture()
        self.cams.capture = lit_capture
        self.assertEqual(self.cams.shots, 0)
        self.queue("capture")
        self.station.step()
        self.assertEqual(self.cams.shots, 1)
        self.assertEqual(self.board.lights, [True])
        self.assertEqual(self.board.commands, [])
        self.station.step()
        self.assertIn("photo_base64", self.api.log[-1][1])
        self.recognizer.predict_jpeg.assert_called_once_with(b"example image")
        self.assertEqual(self.api.log[-1][1]["recognition"], self.recognizer.predict_jpeg.return_value)
        self.queue("open_tray")
        self.station.step()
        self.assertEqual(self.board.commands, ["t", "b"])
        self.assertIs(self.board.lights[-1], False)
        self.api.fail_next_result = True
        with self.assertRaises(Unavailable):
            self.station.step()
        self.station.step()
        self.assertEqual(self.api.log[-1], self.api.log[-2])
        self.assertEqual(self.board.commands, ["t", "b"])
        self.assertEqual(self.journal.session(self.sid)["state"], "done")
        self.assertEqual(self.api.log[-1][0], "mouse_drop_result")
        self.assertEqual(self.api.log[-1][1]["outcome"], "uncertain")  # No reference installed.
        self.assertIs(self.api.log[-1][1]["cycle_confirmed"], True)
        self.assertIn("photo_base64", self.api.log[-1][1])
        self.assertEqual(self.cams.shots, 2)
        self.assertNotIn("a" * 64, self.path.read_bytes().decode("ascii", "ignore"))

    def test_duplicate_and_expired_claim_never_repeat_an_action(self):
        self.station.step()
        job = self.queue("open_tray", expires=-1)
        self.station.step()
        self.assertEqual(self.board.commands, [])
        self.station.dispatch(self.sid, job, time.time() + 20)
        self.assertEqual(self.board.commands, [])
        self.station.step()
        self.assertFalse(self.api.log[-1][1]["success"])

    def test_intake_opens_once_then_closes_before_light_and_camera(self):
        self.assertTrue(self.station.step())  # Verification schedules an immediate claim.
        opening = self.queue("open_intake")
        self.assertTrue(self.station.step())  # Door acknowledgement schedules an immediate report.
        self.api.fail_next_result = True
        with self.assertRaises(Unavailable):
            self.station.step()
        self.assertFalse(self.station.step())
        self.station.dispatch(self.sid, opening, time.time()+100)
        self.assertEqual(self.board.intake_commands, [(opening["id"], "OPEN")])
        self.assertEqual(self.cams.shots, 0)
        capture = self.queue("capture")
        def inspect_light(on):
            self.assertTrue(self.board.intake_closed_for(capture["id"]))
            self.board.lights.append(on)
        self.board.set_tray_light = inspect_light
        self.station.step()
        self.assertEqual(self.board.intake_commands[-1], (capture["id"], "CLOSE"))
        self.assertEqual(self.cams.shots, 1)
        self.assertEqual(self.board.commands, [])

    def test_qr_beeps_once_after_verification_even_if_sound_ack_is_lost(self):
        def lose_ack(sid):
            self.assertEqual(self.journal.session(sid)["state"], "active")
            self.board.qr_beeps.append(sid)
            raise HardwareError("lost buzzer ACK")
        self.board.beep_verified_qr = lose_ack
        self.station.step()
        self.station.verify(self.cams.qr)
        self.station.store = Journal(self.path)
        self.station.store.recover()
        for _ in range(2):  # First intake opening and later manual adjustment.
            self.queue("open_intake")
            self.station.step()
            self.station.step()
        self.assertEqual(len(self.board.intake_commands), 2)
        self.assertEqual(self.board.qr_beeps, [self.sid])

    def test_end_after_removal_closes_once_and_ends_without_tray_or_points(self):
        self.station.step()
        self.queue("open_intake")
        self.station.step()
        self.station.step()
        end = self.queue("end_intake")
        self.station.step()
        self.assertEqual(self.board.intake_commands[-1], (end["id"], "CLOSE"))
        self.station.step()
        self.assertEqual(self.journal.session(self.sid)["state"], "done")
        self.assertEqual(self.api.log[-1][0], "station_result")
        self.assertEqual(self.board.commands, [])

    def test_unacknowledged_light_can_still_report_an_empty_tray(self):
        self.station.step()
        self.recognizer.predict_jpeg.return_value = {
            "model_version": "bin_item_v2", "label": "empty_tray", "confidence": 0.0,
        }
        with patch.object(self.board, "set_tray_light", side_effect=[HardwareError("no light ACK"), None]):
            self.capture_and_report()
        self.assertEqual(self.cams.shots, 1)
        self.assertIsNone(self.station.lit_session)
        self.assertEqual(self.api.log[-1][1]["recognition"]["label"], "empty_tray")
        self.assertIsNone(self.journal.capture_proof(self.sid, self.last_capture))

    def test_adjustment_invalidates_old_photo_even_after_reconnect_or_lost_ack(self):
        self.station.step()
        self.capture_and_report()
        proof = self.last_capture
        self.board.fail = "OPEN"
        self.queue("open_intake")
        self.station.step()
        self.station.step()
        self.assertFalse(self.journal.matched_capture(self.sid, proof))
        self.board.seal = proof  # A stale pre-reconnect heartbeat still cannot authorize this.
        self.queue("open_tray")["capture_id"] = proof
        self.station.step()
        self.assertFalse(self.journal.outstanding()["success"])
        self.assertEqual(self.board.commands, [])

    def test_old_board_or_failed_green_close_never_photographs_or_tips(self):
        self.board.intake_ready = lambda: False
        with self.assertRaises(HardwareError):
            self.station.step()
        self.assertEqual(self.api.log, [])
        self.board.intake_ready = lambda: True
        self.station.step()
        self.board.fail = "CLOSE"
        self.queue("capture")
        self.station.step()
        self.assertFalse(self.journal.outstanding()["success"])
        self.assertEqual(self.cams.shots, 0)
        self.assertEqual(self.board.lights, [])
        self.assertEqual(self.board.commands, [])

    def test_intake_and_tip_protocol_rejects_wrong_boot_proof_and_legacy_firmware(self):
        board = Board("FAKE", threading.Event())
        board.connection = Mock()
        boot = "A" * 16
        proof = "0" * 8 + "-0000-0000-0000-" + "0" * 12
        encoded = "A" * 32
        board.receive(f"D26 V2 {boot}")
        board.receive(f"D33 V1 {'B' * 16} UNKNOWN")
        with self.assertRaises(HardwareError):
            board.move_intake(proof, "OPEN")
        board.connection.write.assert_not_called()
        board.receive(f"D33 V1 {boot} UNKNOWN")
        with self.assertRaises(HardwareError):
            board.tip_sealed_tray(proof)
        board.connection.write.side_effect = lambda _: board.receive(f"D33 ACK {boot} {encoded} CLOSE")
        board.move_intake(proof, "CLOSE")
        board.connection.write.assert_called_once_with(f"INTAKE {boot} {encoded} CLOSE\n".encode())
        board.connection.write.side_effect = lambda _: board.receive(f"D25 ACK {boot} {encoded} TIP")
        board.tip_sealed_tray(proof)
        board.connection.write.assert_called_with(f"TIP {boot} {encoded}\n".encode())
        board.receive(f"D33 V1 {boot} OPEN {'B' * 32}")
        with self.assertRaises(HardwareError):
            board.tip_sealed_tray(proof)
        board.receive("D26 V2 " + "C" * 16)
        self.assertFalse(board.intake_ready())

    def test_intake_uses_matching_status_when_ack_is_missing(self):
        board = Board("FAKE", threading.Event())
        board.connection = Mock()
        boot = "A" * 16
        proof = "00000000-0000-0000-0000-000000000000"
        encoded = "A" * 32
        board.receive(f"D26 V2 {boot}")
        board.receive(f"D33 V1 {boot} UNKNOWN")

        def wrong_statuses(_):
            board.receive(f"D33 V1 {boot} MOVING {encoded}")
            board.receive(f"D33 V1 {boot} CLOSED {encoded}")
            board.receive(f"D33 V1 {boot} OPEN {'B' * 32}")
            board.receive(f"D33 V1 {'B' * 16} OPEN {encoded}")

        board.connection.write.side_effect = wrong_statuses
        with patch("hardware.INTAKE_CONFIRM_TIMEOUT", 0.01), self.assertRaises(HardwareError):
            board.move_intake(proof, "OPEN")

        board.connection.write.reset_mock()
        board.connection.write.side_effect = lambda _: board.receive(f"D33 V1 {boot} OPEN {encoded}")
        board.move_intake(proof, "OPEN")
        board.connection.write.assert_called_once()
        self.assertEqual(board.intake_state, "OPEN")

        board.connection.write.side_effect = lambda _: board.receive(f"D33 V1 {boot} CLOSED {encoded}")
        board.move_intake(proof, "CLOSE")
        self.assertTrue(board.intake_closed_for(proof))

    def test_lost_tip_ack_attempts_home(self):
        self.station.step()
        self.capture_and_report()
        self.queue("open_tray")
        self.board.fail = "t"
        self.station.step()
        self.assertEqual(self.board.commands, ["t", "b"])
        self.assertIs(self.board.lights[-1], False)
        self.station.step()
        self.assertEqual(self.api.log[-1][1]["outcome"], "uncertain")
        self.assertIs(self.api.log[-1][1]["cycle_confirmed"], False)
        self.assertNotIn("photo_base64", self.api.log[-1][1])

    def test_saved_empty_proof_replays_after_reboot_without_recapturing_or_tipping(self):
        self.station.step()
        before = base64.b64encode(b"matched mouse frame").decode()
        after = base64.b64encode(b"empty frame").decode()
        def frame():
            if self.board.commands:
                self.assertEqual(self.board.commands, ["t", "b"])
                return after
            return before
        self.cams.capture = Mock(side_effect=frame)
        self.station.tray_check = Mock()
        self.station.tray_check.classify.return_value = "empty"
        self.capture_and_report()
        tray = self.queue("open_tray")
        self.station.step()
        self.station.tray_check.classify.assert_called_once_with(before, after)
        self.api.fail_next_result = True
        with self.assertRaises(Unavailable):
            self.station.step()
        self.station.store = Journal(self.path)
        self.station.store.recover()
        self.station.step()
        payload = dict(qr_session_id=self.sid, command_id=tray["id"], capture_id=self.last_capture,
                       outcome="empty", photo_base64=after, cycle_confirmed=True)
        self.assertEqual(self.api.log[-2:], [("mouse_drop_result", payload)] * 2)
        self.assertEqual(self.cams.capture.call_count, 2)
        self.assertEqual(self.board.commands, ["t", "b"])
        with self.journal.connect() as db:
            self.assertEqual(db.execute("SELECT count(*) FROM command WHERE photo IS NOT NULL").fetchone()[0], 0)

    def test_camera_loss_after_home_keeps_actual_movement_ack(self):
        self.station.step()
        self.capture_and_report()
        self.cams.capture = Mock(side_effect=HardwareError("No camera frame"))
        self.queue("open_tray")
        self.station.step()
        self.station.step()
        action, result = self.api.log[-1]
        self.assertEqual((action, result["outcome"]), ("mouse_drop_result", "uncertain"))
        self.assertIs(result["cycle_confirmed"], True)
        self.assertNotIn("photo_base64", result)
        self.assertEqual(self.board.commands, ["t", "b"])

    def test_usb_reconnect_between_two_acknowledgements_does_not_confirm_mouse_cycle(self):
        self.station.step()
        self.capture_and_report()
        self.board.send = Mock(side_effect=[7, 8])
        self.queue("open_tray")
        self.station.step()
        self.station.step()
        action, result = self.api.log[-1]
        self.assertEqual(action, "mouse_drop_result")
        self.assertIs(result["cycle_confirmed"], False)
        self.assertEqual(result["outcome"], "uncertain")
        self.assertEqual(self.cams.shots, 1)

    def test_interrupted_mouse_attempt_persists_pending_and_homes_without_retipping(self):
        self.station.step()
        self.capture_and_report()
        tray = str(uuid.uuid4())
        self.journal.begin(tray, self.sid, "open_tray")
        self.journal.arm_tray(tray, self.last_capture)
        self.station.store = Journal(self.path)
        self.station.store.recover()
        self.station.step()
        self.assertEqual(self.api.log[-1], ("mouse_drop_result", dict(qr_session_id=self.sid,
            command_id=tray, capture_id=self.last_capture, outcome="uncertain", cycle_confirmed=False)))
        self.assertEqual(self.board.commands, ["b"])

    def test_charger_has_no_post_return_reward(self):
        self.station.step()
        self.journal.activate(self.sid, time.time()+300, "phone_charger")
        self.recognizer.predict_jpeg.return_value["label"] = "phone_charger"
        self.capture_and_report()
        self.queue("open_tray")
        self.station.step()
        self.station.step()
        self.assertEqual(self.cams.shots, 1)
        self.assertEqual(self.api.log[-1][0], "station_result")
        self.assertTrue(self.api.log[-1][1]["success"])

    def test_charger_cycle_with_reconnect_never_reports_a_successful_disposal(self):
        self.station.step()
        self.journal.activate(self.sid, time.time() + 300, "phone_charger")
        self.recognizer.predict_jpeg.return_value["label"] = "phone_charger"
        self.capture_and_report()
        self.board.send = Mock(side_effect=[4, 5])
        tray = self.queue("open_tray")
        self.station.step()
        self.station.step()
        self.assertEqual(self.api.log[-1], ("station_result", dict(
            qr_session_id=self.sid, command_id=tray["id"], success=False)))
        self.assertEqual(self.cams.shots, 1)

    def prepare_mouse_pending(self):
        self.station.step()
        self.capture_and_report()
        self.queue("open_tray")
        self.station.step()
        self.api.mouse_receipt = {"ok": True, "stage": "mouse_pending", "rephoto_until": utc_iso(time.time()+45)}
        self.station.step()
        self.assertEqual(self.journal.session(self.sid)["state"], "review_photo")

    def test_pending_customer_can_add_only_fresh_camera_evidence_without_motion(self):
        self.prepare_mouse_pending()
        self.station.step()  # No customer button press.
        self.assertEqual(self.cams.shots, 2)
        job = {"id": str(uuid.uuid4()), "expires_at": utc_iso(time.time()+32)}
        self.api.rephoto_jobs.append(job)
        self.station.step()
        self.assertEqual(self.cams.shots, 3)
        self.assertEqual(self.board.lights[-2:], [True, False])
        self.api.fail_next_result = True
        with self.assertRaises(Unavailable):
            self.station.step()
        self.station.store = Journal(self.path)
        self.station.store.recover()
        self.station.step()
        self.assertEqual(self.api.log[-2], self.api.log[-1])
        result = self.api.log[-1]
        self.assertEqual(result, ("mouse_rephoto_result",dict(qr_session_id=self.sid, command_id=job["id"],
                            photo_base64=base64.b64encode(b"example image").decode())))
        self.assertEqual(self.journal.session(self.sid)["state"], "done")
        self.assertEqual(self.board.commands, ["t", "b"])
        self.assertEqual(self.cams.shots, 3)

    def test_rephoto_cannot_take_a_new_customer_or_expired_scene(self):
        self.prepare_mouse_pending()
        self.api.rephoto_jobs.append({"id": str(uuid.uuid4()), "expires_at": utc_iso(time.time()-0.2)})
        self.station.step()
        self.station.step()
        self.assertNotIn("photo_base64", self.api.log[-1][1])
        self.assertEqual(self.cams.shots, 2)
        self.journal.state(self.sid, "review_photo", time.time()+30)
        self.cams.qr = self.cams.qr.replace(self.sid, str(uuid.uuid4()))
        self.station.step()
        self.assertEqual(self.api.log[-1][0], "verify_intake")
        self.assertEqual(self.journal.session(self.sid)["state"], "done")
        self.assertEqual(self.cams.shots, 2)

    def test_legacy_journal_never_claims_explicit_movement(self):
        self.station.step()
        self.capture_and_report()
        self.queue("open_tray")
        self.station.step()
        with self.journal.connect() as db:
            db.execute("UPDATE command SET cycle_confirmed=NULL WHERE kind='open_tray'")
        self.station.store = Journal(self.path)
        self.station.store.recover()
        self.station.step()
        self.assertEqual(self.api.log[-1][0], "mouse_drop_result")
        self.assertNotIn("cycle_confirmed", self.api.log[-1][1])

    def test_home_failure_reports_then_blocks_new_motion_till_home_ack(self):
        self.station.step()
        self.capture_and_report()
        self.queue("open_tray")
        self.board.fail = "b"
        self.station.step()
        self.station.step()
        self.assertEqual(self.api.log[-1][1]["outcome"], "uncertain")
        self.assertTrue(self.journal.needs_home())
        with self.assertRaises(HardwareError):
            self.station.step()
        self.board.fail = None
        self.station.step()
        self.assertFalse(self.journal.needs_home())
        self.assertEqual(self.board.commands.count("t"), 1)

    def test_stop_after_claim_blocks_new_tips(self):
        self.station.step()
        self.capture_and_report()
        self.queue("open_tray")
        self.station.stopping = lambda: True
        self.station.step()
        self.assertEqual(self.board.commands, [])
        self.station.step()
        self.assertFalse(self.api.log[-1][1]["success"])

    def test_capture_retry_reuses_exact_evidence_through_restart(self):
        self.station.step()
        self.queue("capture")
        self.station.step()
        self.api.fail_next_result = True
        with self.assertRaises(Unavailable):
            self.station.step()
        self.station.store = Journal(self.path)
        self.station.store.recover()
        self.station.step()
        self.assertEqual(self.api.log[-1], self.api.log[-2])
        self.assertEqual(self.cams.shots, 1)
        self.assertEqual(self.recognizer.predict_jpeg.call_count, 1)
        self.assertTrue(self.station.store.matched_capture(self.sid, self.last_capture))

    def test_unknown_wrong_category_or_superseded_photo_cannot_tip(self):
        self.station.step()
        self.capture_and_report()
        matched = self.last_capture
        for label in ("unknown", "phone_charger"):
            self.recognizer.predict_jpeg.return_value["label"] = label
            self.capture_and_report()
            for capture_id in (None, self.last_capture, matched):
                self.queue("open_tray")["capture_id"] = capture_id
                self.station.step()
                self.assertEqual(self.board.commands, [])
                self.assertFalse(self.journal.outstanding()["success"])
                # Inspect multiple bad claims without closing this synthetic session.
                self.journal.reported(self.journal.outstanding())

    def test_model_failure_keeps_photo_but_blocks_open(self):
        self.station.step()
        self.recognizer.predict_jpeg.side_effect = ValueError("Invalid image")
        self.capture_and_report()
        self.assertIn("photo_base64", self.api.log[-1][1])
        self.assertNotIn("recognition", self.api.log[-1][1])
        self.queue("open_tray")
        self.station.step()
        self.assertEqual(self.board.commands, [])

    def test_existing_journal_upgrades_without_authorizing_legacy_photo(self):
        path = self.path.with_name("legacy.db")
        db = sqlite3.connect(path)
        with db:
            db.execute("CREATE TABLE session (id TEXT PRIMARY KEY, request TEXT, state TEXT, deadline REAL)")
            db.execute("""CREATE TABLE command (id TEXT PRIMARY KEY, session TEXT, kind TEXT, phase TEXT,
                       success INTEGER, photo TEXT)""")
            db.execute("INSERT INTO session VALUES ('s','r','active',1)")
            db.execute("INSERT INTO command VALUES ('c','s','capture','done',1,NULL)")
        db.close()
        upgraded = Journal(path)
        self.assertIsNone(upgraded.session("s")["declared_category"])
        self.assertFalse(upgraded.matched_capture("s", "c"))

    def test_crash_recovers_only_home(self):
        self.station.step()
        self.journal.begin(str(uuid.uuid4()), self.sid, "open_tray")
        self.journal.home(True)
        self.station.store = Journal(self.path)
        self.station.store.recover()
        self.station.step()
        self.assertEqual(self.board.commands, ["b"])
        self.assertFalse(self.api.log[-1][1]["success"])

    def test_lost_verify_response_never_operates_tray(self):
        self.api.verify_response_lost = True
        with self.assertRaises(Unavailable):
            self.station.step()
        rid = self.api.log[-1][1]["request_id"]
        self.cams.qr = None
        self.station.step()
        self.assertEqual(self.api.log[-1], ("abort_session", {"qr_session_id": self.sid, "request_id": rid}))
        self.assertEqual(self.board.commands, [])
        self.assertEqual(self.board.qr_beeps, [])

    def test_demo_and_other_qrs_ignored(self):
        for qr in ["ECOCYCLE-TEST-001", self.cams.qr.replace(":disposal:", ":demo-disposal:"), "hello", None]:
            self.cams.qr = qr
            self.station.step()
        self.assertTrue(all(action == "intake_recovery_claim" for action, _ in self.api.log))
        self.assertEqual(self.board.intake_commands, [])
        self.assertEqual(self.board.qr_beeps, [])

    def test_expired_visit_only_moves_door_after_server_claim(self):
        self.station.step()
        self.cams.qr = None
        self.journal.state(self.sid, "active", time.time() - 1)
        self.station.step()
        self.assertEqual(self.board.intake_commands, [])
        close_id = str(uuid.uuid4())
        original_post = self.api.post

        def post(action, **fields):
            if action == "intake_recovery_claim":
                return {"qr_session_id": self.sid, "command": {
                    "id": close_id, "kind": "end_intake", "expires_at": utc_iso(time.time() + 15),
                }}
            return original_post(action, **fields)

        with patch.object(self.api, "post", side_effect=post):
            self.station.step()
            self.station.step()
            self.station.step()
        self.assertEqual(self.board.intake_commands, [(close_id, "CLOSE")])
        self.assertEqual(self.api.log[-1], ("station_result", {
            "qr_session_id": self.sid, "command_id": close_id, "success": True,
        }))
    def test_refused_qr_never_beeps(self):
        with patch.object(self.api, "post", side_effect=Refused("expired")), self.assertRaises(Refused):
            self.station.step()
        self.assertEqual(self.board.qr_beeps, [])

    def test_sequence_survives_restart_and_clock_regression(self):
        with patch("time.time", return_value=99999999):
            first = self.journal.sequence()
        with patch("time.time", return_value=100):
            self.assertGreater(Journal(self.path).sequence(), first)

    def test_two_process_lock(self):
        with station_lock(self.path.with_suffix(".lock")):
            with self.assertRaises(HardwareError):
                with station_lock(self.path.with_suffix(".lock")):
                    self.fail("double lock")

    def test_median_and_no_echo_never_become_full(self):
        board = Board("FAKE", threading.Event())
        board.connection = object()
        with patch("time.monotonic", return_value=1):
            for line in ["Distance: 20.0 cm", "Distance: 395.0 cm", "Distance: 21.0 cm", "Distance: No echo"]:
                board.receive(line)
            self.assertEqual(board.sample()[1][1], 21)
        with patch("time.monotonic", return_value=10):
            board.receive("Distance: No echo")
            self.assertEqual(board.sample(), (True, None))
        for cm, expected in [(65, 0), (50, 0), (30, 50), (10, 100), (3, 100)]:
            self.assertEqual(fill_percent(cm, empty=50, full=10), expected)

    def test_light_protocol_does_not_write_to_old_firmware_or_accept_servo_echo(self):
        board = Board("FAKE", threading.Event())
        board.connection = Mock()
        board.set_tray_light(True)
        board.connection.write.assert_not_called()
        board.receive("D27 LIGHT V1")
        board.connection.write.side_effect = lambda wire: board.receive("Blue tray D25 servo command: 0")
        with patch("hardware.ACK_TIMEOUT", 0.01), self.assertRaises(HardwareError):
            board.set_tray_light(True)
        board.connection.write.assert_called_once_with(b"LIGHT ON\n")
        board.connection.write.side_effect = lambda wire: board.receive("D27 ACK OFF")
        board.set_tray_light(False)

    def test_buzzer_requires_capability_and_matching_ack_for_current_boot_and_session(self):
        board = Board("FAKE", threading.Event())
        board.connection = Mock()
        boot, sid = "B" * 16, wire_id(self.sid)
        board.receive(f"D26 V2 {boot}")
        board.beep_verified_qr(self.sid)
        board.connection.write.assert_not_called()
        board.receive("D32 BUZZER V1")
        board.connection.write.side_effect = lambda _: board.receive(f"D32 ACK {boot} {sid} QR")
        board.beep_verified_qr(self.sid)
        board.connection.write.assert_called_once_with(f"BEEP {boot} {sid} QR\n".encode("ascii"))
        board.connection.write.side_effect = lambda _: board.receive(f"D32 ACK {boot} {'P'*32} QR")
        with patch("hardware.ACK_TIMEOUT", 0.01), self.assertRaises(HardwareError):
            board.beep_verified_qr(self.sid)
        board.receive(f"D26 V2 {'C'*16}")
        board.connection.write.reset_mock()
        board.beep_verified_qr(self.sid)
        board.connection.write.assert_not_called()

    def test_customer_cancel_and_evidence_deadline_extinguish_tray(self):
        self.station.step()
        self.capture_and_report()
        self.station.light_renew_at = 0
        self.station.step()
        self.assertEqual(self.board.lights, [True, True])
        with patch.object(self.api, "post", side_effect=Refused("session_closed")), self.assertRaises(Refused):
            self.station.step()
        self.assertIs(self.board.lights[-1], False)
        self.journal.activate(self.sid, time.time() + 20, "computer_mouse")
        self.capture_and_report()
        self.journal.state(self.sid, "active", time.time() - 1)
        self.station.step()
        self.assertEqual(self.board.lights[-2:], [True, False])

    def test_rejected_capture_extinguishes_tray(self):
        self.station.step()
        self.recognizer.predict_jpeg.return_value["label"] = "phone_charger"
        self.capture_and_report()
        self.assertEqual(self.board.lights, [True, False])
        self.cams.capture = Mock(side_effect=HardwareError("camera unavailable"))
        self.capture_and_report()
        self.assertEqual(self.board.lights[-2:], [True, False])

    def test_configuration(self):
        with patch.dict(os.environ, {"ECOCYCLE_SUPABASE_URL": "https://example.supabase.co",
                                     "ECOCYCLE_DEVICE_TOKEN": self.sid + "." + "e" * 64}):
            cfg, mode = parse_settings(["--telemetry-only", "--empty-cm", "50", "--full-cm", "10"])
            self.assertEqual((cfg["port"], mode), ("COM7", "telemetry"))

    def test_telemetry_posts_median_and_derived_fill_in_the_same_sample(self):
        stop = threading.Event()
        board = Board("FAKE", stop)
        board.connection = object()
        stamp = time.time()
        with patch("time.time", return_value=stamp):
            for line in ("Distance: 9.0 cm", "Distance: 24.0 cm", "Distance: 300.0 cm"):
                board.receive(line)
            with patch.object(stop, "wait", side_effect=lambda _: stop.set()):
                telemetry_loop(self.journal, self.api, board, stop, empty=40, full=8, interval=10)
        self.assertEqual(len(self.api.log), 1)
        action, data = self.api.log[0]
        self.assertEqual(action, "telemetry")
        self.assertEqual((data["distance_cm"], data["fill_level"], data["sampled_at"]),
                         (24.0, 50.0, utc_iso(stamp)))
        self.assertGreater(data["sequence"], 0)

    def test_serial_command_requires_correct_motor_ack(self):
        board = Board("FAKE", threading.Event())
        board.last_contact = time.monotonic()
        class Port:
            def write(_, command):
                angle = 0 if command == b"t" else 200
                board.receive("Black door D26 servo command: 0")  # Must not acknowledge D25.
                self.assertIsNone(board.observed_ack)
                board.receive(f"Blue tray D25 servo command: {angle}")
        board.connection = Port()
        with self.assertRaises(HardwareError):
            board.send("t")
        board.send("b")

    def test_local_http_contract(self):
        events = []
        token = self.sid + "." + "d" * 64
        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass
            def do_POST(self):
                fields = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
                events.append((self.path, self.headers["Authorization"], fields))
                failed = fields["action"] == "station_claim"
                self.send_response(409 if failed else 200)
                self.end_headers()
                self.wfile.write(json.dumps({"ok": not failed, "code": "session_closed" if failed else "ok"}).encode())
        with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            try:
                api = API("http://127.0.0.1:" + str(server.server_port), token)
                api.post("telemetry", sequence=42, fill_level=35, sampled_at="2026-11-21T00:00:00.000Z")
                with self.assertRaisesRegex(Refused, "session_closed"):
                    api.post("station_claim", qr_session_id=self.sid)
            finally:
                server.shutdown()
                thread.join()
        self.assertEqual(events[0][:2], ("/functions/v1/smart-bin-device", "Bearer " + token))
        self.assertEqual(events[0][2]["fill_level"], 35)
        self.assertEqual(events[1][2]["qr_session_id"], self.sid)

    def test_camera_switch_real_decoder_and_jpeg(self):
        try:
            import cv2
            import numpy
        except ImportError:
            self.skipTest("Install station requirements for camera codec tests")
        symbol = cv2.QRCodeEncoder_create().encode(self.cams.qr)
        symbol = cv2.copyMakeBorder(symbol, 4, 4, 4, 4, cv2.BORDER_CONSTANT, value=255)
        front_frame = cv2.cvtColor(cv2.resize(symbol, None, fx=7, fy=7, interpolation=cv2.INTER_NEAREST),
                                   cv2.COLOR_GRAY2BGR)
        inner_frame = numpy.full((480, 640, 3), (30, 100, 145), dtype=numpy.uint8)
        open_indices = set()
        calls = []
        class Camera:
            def __init__(_, index, hd=False):
                self.assertFalse(open_indices, "Only one camera may occupy the shared USB bus")
                open_indices.add(index)
                calls.append((index, hd))
                _.index = index
            def read(_):
                return True, front_frame if _.index == 2 else inner_frame
            def release(_):
                open_indices.remove(_.index)
        stop = threading.Event()
        cams = Cameras(2, 0, stop, QR)
        with patch("hardware.open_camera", side_effect=Camera):
            thread = threading.Thread(target=cams.scan, daemon=True)
            thread.start()
            try:
                for _ in range(100):
                    if cams.current_qr():
                        break
                    time.sleep(0.02)
                self.assertEqual(cams.current_qr(), self.cams.qr)
                self.assertEqual(calls, [(2, True)])
                image = base64.b64decode(cams.capture(), validate=True)
                decoded = cv2.imdecode(numpy.frombuffer(image, dtype=numpy.uint8), cv2.IMREAD_COLOR)
                self.assertEqual(decoded.shape[:2], (480, 640))
                self.assertLessEqual(len(image), 256 * 1024)
            finally:
                stop.set()
                thread.join(3)
        self.assertFalse(open_indices)
        self.assertEqual(calls[:2], [(2, True), (0, False)])

    def test_flutter_qr_in_small_tilted_blurred_phone_image(self):
        import cv2
        import numpy as np
        reader = FrontQrReader(QR)
        if reader.zxing is None:
            self.skipTest("Install zxing-cpp for difficult optical cases")
        # Fixture is the actual matrix from the app's Dart zxing2 Encoder.encode(..., M).
        # Only synthetic UUID and token bytes were used. Render a 135px symbol in a 720p frame.
        modules = cv2.imread(str(Path(__file__).parent / "test_data/flutter_disposal_modules.png"), 0)
        symbol = cv2.copyMakeBorder(modules, 4, 4, 4, 4, cv2.BORDER_CONSTANT, value=255)
        symbol = cv2.resize(symbol, (400, 400), interpolation=cv2.INTER_NEAREST)
        src = np.float32([[0, 0], [399, 0], [399, 399], [0, 399]])
        dst = np.float32([[520, 264], [655, 267.75], [630, 399], [512.5, 391.5]])
        image = cv2.warpPerspective(symbol, cv2.getPerspectiveTransform(src, dst), (1280, 720), borderValue=155)
        image = cv2.GaussianBlur(image, (5, 5), 0.9)
        status, payload = reader.decode(cv2.cvtColor(image, cv2.COLOR_GRAY2BGR))
        self.assertEqual(status, reader.DISPOSAL)
        expected = "ecocycle:disposal:v1:00000000-0000-0000-0000-000000000000:" + "00112233445566778899aabbccddeeff" * 2
        self.assertEqual(payload, expected)

    def test_opencv_fallback_and_diagnostic_states(self):
        import cv2
        import numpy as np
        reader = FrontQrReader(QR)
        reader.zxing = None
        def frame(modules):
            symbol = cv2.copyMakeBorder(modules, 4, 4, 4, 4, cv2.BORDER_CONSTANT, value=255)
            return cv2.cvtColor(cv2.resize(symbol, None, fx=7, fy=7, interpolation=cv2.INTER_NEAREST),
                                cv2.COLOR_GRAY2BGR)
        # Fixed symbol layout makes this OpenCV-only diagnostic independent of
        # randomly generated UUIDs and the QR encoder's corresponding mask.
        diagnostic_qr = "ecocycle:disposal:v1:00000000-0000-4000-8000-000000000001:" + "a" * 64
        symbol = cv2.QRCodeEncoder_create().encode(diagnostic_qr)
        self.assertEqual(reader.decode(frame(symbol)), (reader.DISPOSAL, diagnostic_qr))
        other = cv2.QRCodeEncoder_create().encode("test QR for another workflow")
        self.assertEqual(reader.decode(frame(other)), (reader.UNRELATED, None))
        symbol[12:34, 12:34] = 255
        self.assertEqual(reader.decode(frame(symbol)), (reader.UNREADABLE, None))
        self.assertEqual(reader.decode(np.full((480, 640, 3), 128, np.uint8)), (reader.NO_OUTLINE, None))

    def test_advisories_are_rate_limited_and_do_not_log_payload(self):
        reader = FrontQrReader(QR)
        with self.assertLogs("station", level="INFO") as captured, patch("time.monotonic", return_value=1):
            for _ in range(10):
                reader.report(reader.UNREADABLE)
                reader.report(reader.NO_OUTLINE)
                reader.report(reader.DISPOSAL)
        self.assertEqual(len(captured.output), 3)
        self.assertTrue(all("ecocycle:disposal" not in line for line in captured.output))

    def test_alignment_is_opt_in_and_handles_window_close(self):
        import cv2
        import numpy as np
        marker = self.path.with_suffix(".preview")
        view = AlignmentView(marker)
        image = np.zeros((60, 80, 3), np.uint8)
        with patch.object(cv2, "imshow") as show, patch.object(cv2, "waitKey", return_value=-1), \
                patch.object(cv2, "destroyWindow"), patch.object(cv2, "getWindowProperty", return_value=0):
            view.update(image, "test")
            show.assert_not_called()
            marker.touch()
            view.update(image, "test")
            show.assert_called_once()
            view.update(image, "test")
            self.assertFalse(marker.exists())
            self.assertFalse(view.visible)


if __name__ == "__main__":
    unittest.main()
