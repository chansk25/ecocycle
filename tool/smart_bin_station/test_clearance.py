"""Offline collector contract and serial protocol regressions. Never open hardware."""
import tempfile
import threading
import time
import unittest
from pathlib import Path
from unittest.mock import patch
import uuid

from hardware import Board, HardwareError, wire_id
from station import Clearance, Journal, Refused, Station, Unavailable, parse_settings, utc_iso


class ClearanceTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.path = Path(tmp.name) / "private.sqlite3"
        self.store = Journal(self.path)
        self.board = Board("no-device", threading.Event())
        self.boot, self.tap, self.uid = "ABCDEFGHIJKLMNOP", "PPPPPPPPOOOOOOOO", "04AABBCC"
        self.task = str(uuid.uuid4())
        self.calls, self.writes = [], []
        self.jobs = []
        self.deny = self.drop = False
        self.clearance = Clearance(self.store, self, self.board, lambda: False)
        parent = self
        class FakeSerial:
            def write(_, wire):
                parent.writes.append(wire)
                parts = wire.decode("ascii").split()
                if parts[0] in ("HOME", "SKIP"):
                    parent.board.receive(f"D26 ACK {parts[1]} {parts[0]}")
                else:
                    _, boot, cid, action, *tap = parts
                    parent.board.receive(f"D26 ACK {boot} {cid} {action}")
        self.board.connection = FakeSerial()
        self.board.receive("D26 V2 " + self.boot)

    def post(self, action, **params):
        self.calls.append((action, params))
        if action == "clearance_scan":
            if self.drop:
                self.drop = False
                raise Unavailable("network unavailable")
            if self.deny:
                raise Refused("card_denied")
            return {"ok": True, "task_id": self.task, "replayed": False}
        if action == "clearance_claim":
            return {"ok": True, "command": self.jobs.pop(0) if self.jobs else None}
        if action == "clearance_result" and self.drop:
            self.drop = False
            raise Unavailable("lost ack")
        return {"ok": True}

    def present(self):
        self.board.receive(f"D26 UID {self.boot} {self.tap} {self.uid}")

    def boot_decision(self, **overrides):
        return dict(dict(ok=True, boot_id=self.boot, allow_home=True, reason="idle",
                         expires_at=utc_iso(time.time() + 6)), **overrides)

    def boot_step(self, answer, effect=None):
        self.board.receive("D26 HOME " + self.boot)
        normal_post = self.post
        def respond(action, **fields):
            if action != "boot_home":
                return normal_post(action, **fields)
            self.calls.append((action, fields))
            if effect:
                effect()
            if isinstance(answer, Exception):
                raise answer
            return answer
        with patch.object(self.clearance.api, "post", side_effect=respond):
            self.clearance.next_poll = float("inf")
            self.clearance.step()

    def test_startup_home_once_per_boot_including_station_reconnect(self):
        self.boot_step(self.boot_decision())
        self.boot_step(self.boot_decision())
        self.assertEqual(self.writes, [f"HOME {self.boot}\n".encode()])
        self.board.clear_door()
        self.clearance = Clearance(Journal(self.path), self, self.board, lambda: False)
        self.board.receive("D26 V2 " + self.boot)
        self.boot_step(self.boot_decision())
        self.assertEqual(self.writes[-1], f"SKIP {self.boot}\n".encode())
        self.assertEqual(self.calls, [("boot_home", {"boot_id": self.boot})])
        self.assertIsNone(self.store.door_report())

    def test_startup_denials_expiry_offline_and_malformed_grants(self):
        for char, changes in zip("ABCDEFGHI", [
                {"allow_home":False,"reason":"collector_active"}, {"allow_home":False,"reason":"door_unconfirmed"},
                {"boot_id":"P"*16}, {"expires_at":utc_iso(time.time()-5)}, {"allow_home":1},
                {"reason":"unknown"}, {"ok":False}, Unavailable("down"), Refused("denied")]):
            with self.subTest(case=char):
                self.boot = char*16
                self.board.receive("D26 V2 " + self.boot)
                self.boot_step(changes if isinstance(changes, Exception) else self.boot_decision(**changes))
                self.boot_step(self.boot_decision())  # the cloud becoming idle cannot reverse a skipped boot
                self.assertEqual(self.writes[-1], f"SKIP {self.boot}\n".encode())
        self.assertFalse(any(w.startswith(b"HOME ") for w in self.writes))

    def test_rfid_or_reboot_while_awaiting_cloud_invalidates_boot_home(self):
        self.boot_step(self.boot_decision(),effect=lambda:self.board.receive("D26 V2 "+"E"*16))
        self.boot = "E"*16
        self.boot_step(self.boot_decision(),effect=self.present)
        self.assertFalse(any(w.startswith(b"HOME ") for w in self.writes))

    def test_withholds_home_on_slow_response_and_mismatched_firmware_offer(self):
        self.board.receive("D26 HOME " + "J"*16)
        self.assertIsNone(self.board.take_boot_home_offer())
        self.board.receive("D26 HOME " + self.boot)
        offer = self.board.take_boot_home_offer()
        now = time.monotonic()
        def slow_response(*args, **kwargs):
            nonlocal now
            now += 3.1
            return self.boot_decision()
        with patch("station.time.monotonic", side_effect=lambda: now), \
                patch.object(self.clearance.api, "post", side_effect=slow_response):
            self.clearance.check_boot_home(offer)
        self.assertEqual(self.writes, [f"SKIP {self.boot}\n".encode()])

    def job(self, kind="open_door", task=None):
        return dict(id=str(uuid.uuid4()), kind=kind, task_id=task or self.task, expires_at=utc_iso(time.time()+15))

    def test_authorized_flow_never_reopens_or_closes_without_own_command(self):
        self.present()
        opened = self.job()
        self.clearance.step()
        self.assertEqual(self.writes, [])
        self.jobs.append(opened)
        self.clearance.next_poll = 0
        self.clearance.step()
        self.assertEqual(len(self.writes), 1)
        self.assertTrue(self.writes[0].endswith((" OPEN " + self.tap + "\n").encode()))
        self.assertTrue(set(self.writes[0]).isdisjoint(b"tbxc456"))
        self.drop = True
        with self.assertRaises(Unavailable):
            self.clearance.step()
        # Restart can retry the same result, never the motor command.
        self.store.recover()
        self.clearance = Clearance(self.store, self, self.board, lambda: False)
        self.clearance.step()
        self.assertEqual(self.calls[-1], self.calls[-2])
        self.assertTrue(self.calls[-1][1]["success"])
        self.jobs.append(opened)
        self.clearance.step()
        self.assertEqual(len(self.writes), 1)
        self.jobs.append(self.job("close_door"))
        self.clearance.next_poll = 0
        self.clearance.step()
        self.assertTrue(self.writes[-1].endswith(b" CLOSE\n"))
        self.clearance.step()
        self.assertEqual(len(self.writes), 2)
        self.assertNotIn(self.uid.encode(), self.path.read_bytes())

    def test_wrong_card_wrong_task_or_interrupted_scan_never_opens(self):
        self.deny = True
        self.present()
        self.clearance.step()
        self.assertEqual([a for a, _ in self.calls], ["clearance_scan"])
        self.deny = False
        self.tap = "M"*16
        self.present()
        self.drop = True
        with self.assertRaises(Unavailable):
            self.clearance.step()
        self.jobs.append(self.job(task=str(uuid.uuid4())))
        self.clearance.step()
        self.assertEqual(self.calls[1], self.calls[2])  # Same request ID on scan retry.
        self.assertEqual(self.writes, [])
        self.clearance.step()
        self.assertFalse(self.calls[-1][1]["success"])

    def test_boot_or_replaced_tap_invalidates_open(self):
        for replace in ("reboot", "other card"):
            with self.subTest(replace=replace):
                self.board.receive("D26 V2 " + self.boot)
                self.tap = ("G" if replace == "reboot" else "H")*16
                self.present()
                self.clearance.step()
                if replace == "reboot":
                    self.board.receive("D26 V2 " + "B"*16)
                else:
                    self.board.receive(f"D26 UID {self.boot} {'I'*16} AAAAAAAA")
                self.clearance.dispatch(self.job(), (self.boot, self.board.generation))
                self.clearance.step()
                self.assertFalse(self.calls[-1][1]["success"])
        self.assertEqual(self.writes, [])

    def test_old_firmware_or_unrecognized_uid_never_authorizes(self):
        self.board.receive("Black door D26: 5 = 90 deg")
        self.board.receive("Distance: 12.0 cm")
        self.board.receive("RFID: Card detected")
        self.present()
        self.clearance.step()
        self.assertEqual(self.calls, [])
        self.assertEqual(self.writes, [])
        self.board.receive("D26 V2 " + self.boot)
        for uid in ("010203", "04aaBBcc", "0F:AA:22:33", "04AA"):
            self.board.receive(f"D26 UID {self.boot} {self.tap} {uid}")
            self.assertIsNone(self.board.take_card())
        for nonce, uid in zip("JKL", ("01020304", "04AABBCCDDEEFF", "04AABBCCDDEEFF123456")):
            self.board.receive(f"D26 UID {self.boot} {nonce*16} {uid}")
            self.assertEqual(self.board.take_card().uid, uid)

    def test_black_ack_needs_exact_command_action_and_boot(self):
        self.present()
        card = self.board.take_card()
        parent = self
        class WrongAck:
            def write(_, wire):
                _, boot, cid, action, _ = wire.decode().split()
                for msg in (f"D26 ACK {boot} {cid} CLOSE", "Blue tray D25 servo command: 0",
                            f"D26 ACK {'J'*16} {cid} {action}", f"D26 ACK {boot} {'A'*32} {action}"):
                    parent.board.receive(msg)
        self.board.connection = WrongAck()
        with patch("hardware.ACK_TIMEOUT", 0.01), self.assertRaises(HardwareError):
            self.board.send_door(str(uuid.uuid4()), "OPEN", self.board.door_session(), card)

    def test_crash_during_command_reports_unknown_and_never_repeats_it(self):
        job = self.job()
        self.store.start_door(job["id"], self.task, job["kind"])
        self.store.recover()
        self.clearance.step()
        self.assertEqual(self.calls[-1], ("clearance_result", dict(
            task_id=self.task, command_id=job["id"], success=False)))
        self.jobs.append(job)
        self.clearance.step()
        self.assertEqual(self.writes, [])

    def test_read_card_mode_needs_no_cloud_and_five_second_tray_budget(self):
        cfg, mode = parse_settings(["--port", "COM7", "--read-card"])
        self.assertEqual((mode, cfg["port"]), ("read-card", "COM7"))
        station = Station(self.store, self, self.board, None, threading.Event())
        sid = str(uuid.uuid4())
        capture_id = str(uuid.uuid4())
        self.store.start(sid)
        self.store.activate(sid, time.time()+60, "computer_mouse")
        self.store.begin(capture_id, sid, "capture")
        self.store.result(capture_id, True, "jpeg", {
            "model_version": "bin_item_v2", "label": "computer_mouse", "confidence": 0.99,
        })
        self.store.reported(self.store.outstanding())
        self.board.receive(f"D33 V1 {self.boot} CLOSED {wire_id(capture_id)}")
        job = dict(self.job("open_tray"), capture_id=capture_id, expires_at=utc_iso(time.time()+8))
        station.dispatch(sid, job, time.time()+30)
        self.assertFalse(self.store.outstanding()["success"])
        job = dict(self.job("open_tray"), capture_id=capture_id)
        with patch.object(self.board, "tip_sealed_tray", return_value=1) as tip, \
                patch.object(self.board, "send", return_value=1) as send, patch("station.time.sleep") as dwell:
            station.dispatch(sid, job, time.time()+30)
            tip.assert_called_once_with(capture_id)
            send.assert_called_once_with("b")
            dwell.assert_called_once_with(5)

    def test_lost_claim_response_recovery_only_for_matching_local_receipt(self):
        job = self.job()
        own = self.store.new_claim()
        with patch.object(self, "post", return_value={"command": None, "unconfirmed_command": dict(
                job, request_id=str(uuid.uuid4()))}):
            self.clearance.step()
        self.assertIsNone(self.store.door_report())  # Different installation or missing database.
        self.clearance.next_poll = 0
        with patch.object(self, "post", return_value={"command": None, "unconfirmed_command": dict(
                job, request_id=own)}):
            self.clearance.step()
        self.assertEqual(self.store.door_report()["success"], 0)
        self.clearance.step()
        self.assertFalse(self.calls[-1][1]["success"])
        self.assertEqual(self.writes, [])
