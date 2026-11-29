"""EcoCycle PC station: authenticated capacity, mobile QR, requested camera and tray."""
import argparse
import base64
from contextlib import contextmanager
from datetime import datetime, timezone
import hashlib
import http.client
import json
import logging
import math
import os
from pathlib import Path
import re
import sqlite3
import sys
import threading
import time
from urllib import error, parse, request
import uuid

from hardware import ACK_TIMEOUT, Board, Cameras, HardwareError, preview


UUID = r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}"
QR = re.compile(r"ecocycle:disposal:v1:(" + UUID + r"):[0-9a-f]{64}")
TOKEN = re.compile(UUID + r"\.[0-9a-f]{64}")
LOG = logging.getLogger("station")


class Unavailable(Exception):
    pass


class Refused(Exception):
    pass


class NoRedirect(request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


class API:
    def __init__(self, url, token):
        self.endpoint = url.rstrip("/") + "/functions/v1/smart-bin-device"
        self.token = token

    def post(self, action, **data):
        req = request.Request(self.endpoint, json.dumps({"action": action, **data}).encode(),
                              {"Content-Type": "application/json", "Authorization": "Bearer " + self.token})
        try:
            with request.build_opener(NoRedirect()).open(req, timeout=6) as res:
                answer = json.loads(res.read(64 * 1024))
        except error.HTTPError as exc:
            with exc:
                try:
                    body = json.loads(exc.read(2048))
                    code = str(body.get("code", "http_error"))
                except (ValueError, AttributeError):
                    code = "http_error"
            if exc.code in (408, 425, 429) or exc.code >= 500:
                raise Unavailable(f"HTTP {exc.code}") from None
            raise Refused(code) from None
        except (OSError, ValueError, http.client.HTTPException) as exc:
            raise Unavailable("device endpoint unreachable or invalid response") from exc
        if not isinstance(answer, dict) or answer.get("ok") is not True:
            raise Unavailable("device endpoint did not acknowledge request")
        return answer


def fill_percent(cm, empty, full):
    if not (math.isfinite(empty) and math.isfinite(full) and empty > full > 0):
        raise ValueError("empty_cm must be greater than full_cm and both must be positive")
    return round(max(0.0, min(100.0, 100.0 * (empty - cm) / (empty - full))), 1)


def utc_iso(seconds):
    return datetime.fromtimestamp(seconds, timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z")


def deadline(value):
    try:
        dt = datetime.fromisoformat(value.replace("Z", "+00:00"))
        return dt.timestamp() if dt.tzinfo else 0
    except (ValueError, TypeError, AttributeError, OverflowError):
        return 0


class Journal:
    """Only ids, acknowledgements and unsent bounded photos. Never persist the QR/token."""
    def __init__(self, path):
        self.path = path
        with self.connect() as db:
            db.executescript("""
                CREATE TABLE IF NOT EXISTS kv (key TEXT PRIMARY KEY, value INTEGER NOT NULL);
                CREATE TABLE IF NOT EXISTS session (
                    id TEXT PRIMARY KEY, request TEXT NOT NULL, state TEXT NOT NULL, deadline REAL NOT NULL,
                    declared_category TEXT);
                CREATE TABLE IF NOT EXISTS command (
                    id TEXT PRIMARY KEY, session TEXT NOT NULL, kind TEXT NOT NULL, phase TEXT NOT NULL,
                    success INTEGER, photo TEXT, recognition TEXT, capture_id TEXT, drop_outcome TEXT,
                    cycle_confirmed INTEGER);
                CREATE TABLE IF NOT EXISTS clearance_command (
                    id TEXT PRIMARY KEY, task TEXT NOT NULL, kind TEXT NOT NULL, created REAL NOT NULL,
                    success INTEGER, reported INTEGER NOT NULL DEFAULT 0);
                CREATE TABLE IF NOT EXISTS clearance_claim (id TEXT PRIMARY KEY, created REAL NOT NULL);
                """)
            db.execute("BEGIN IMMEDIATE")
            if "declared_category" not in {row["name"] for row in db.execute("PRAGMA table_info(session)")}:
                db.execute("ALTER TABLE session ADD COLUMN declared_category TEXT")
            existing = {row["name"] for row in db.execute("PRAGMA table_info(command)")}
            for column in ("recognition", "capture_id", "drop_outcome"):
                if column not in existing:
                    db.execute(f"ALTER TABLE command ADD COLUMN {column} TEXT")
            if "cycle_confirmed" not in existing:
                db.execute("ALTER TABLE command ADD COLUMN cycle_confirmed INTEGER")

    def connect(self):
        # Use closing transactions rather than sharing connections across hardware/network threads.
        return Connection(self.path)

    def sequence(self):
        with self.connect() as db:
            db.execute("BEGIN IMMEDIATE")
            row = db.execute("SELECT value FROM kv WHERE key='sequence'").fetchone()
            # Wall-clock milliseconds also provide a new default if an operator moves the station.
            n = max((row["value"] if row else 0) + 1, int(time.time() * 1000))
            db.execute("INSERT OR REPLACE INTO kv VALUES ('sequence',?)", (n,))
            return n

    def session(self, sid):
        with self.connect() as db:
            return db.execute("SELECT * FROM session WHERE id=?", (sid,)).fetchone()

    def start(self, sid):
        with self.connect() as db:
            db.execute("INSERT OR IGNORE INTO session(id,request,state,deadline) VALUES (?,?,'verifying',?)",
                       (sid, str(uuid.uuid4()), time.time() + 180))
        return self.session(sid)

    def state(self, sid, state, end=None):
        with self.connect() as db:
            db.execute("UPDATE session SET state=?,deadline=coalesce(?,deadline) WHERE id=?", (state, end, sid))

    def activate(self, sid, end, category):
        with self.connect() as db:
            db.execute("UPDATE session SET state='done' WHERE state='review_photo' AND id<>?", (sid,))
            db.execute("UPDATE session SET state='active',deadline=?,declared_category=? WHERE id=?",
                       (end, category, sid))

    def active(self):
        with self.connect() as db:
            db.execute("UPDATE session SET state='done' WHERE deadline <= ? AND state<>'done'", (time.time(),))
            db.execute("""UPDATE command SET photo=NULL WHERE kind='capture' AND phase='done'
                       AND photo IS NOT NULL AND session IN (SELECT id FROM session WHERE state='done')""")
            return db.execute("""SELECT * FROM session WHERE state IN ('active','aborting','review_photo')
                              ORDER BY state='review_photo',deadline DESC LIMIT 1""").fetchone()

    def begin(self, cid, sid, kind):
        with self.connect() as db:
            return db.execute("INSERT OR IGNORE INTO command(id,session,kind,phase) VALUES (?,?,?,'running')",
                              (cid, sid, kind)).rowcount == 1

    def home(self, required):
        with self.connect() as db:
            db.execute("INSERT OR REPLACE INTO kv VALUES ('home',?)", (required,))

    def needs_home(self):
        with self.connect() as db:
            return db.execute("SELECT 1 FROM kv WHERE key='home' AND value=1").fetchone() is not None

    def arm_tray(self, cid, mouse_capture):
        with self.connect() as db:
            db.execute("INSERT OR REPLACE INTO kv VALUES ('home',1)")
            if mouse_capture:
                # An interruption beyond here has an uncertain physical outcome.
                db.execute("UPDATE command SET phase='mouse_moving',capture_id=?,drop_outcome='uncertain',cycle_confirmed=0 WHERE id=?",
                           (mouse_capture, cid))

    def result(self, cid, success, photo=None, recognition=None, drop_outcome=None, cycle_confirmed=None):
        with self.connect() as db:
            db.execute("""UPDATE command SET phase='report',success=?,photo=?,recognition=?,drop_outcome=?,
                       cycle_confirmed=coalesce(?,cycle_confirmed) WHERE id=?""",
                       (success, photo, json.dumps(recognition, allow_nan=False) if recognition else None,
                        drop_outcome, cycle_confirmed, cid))

    def capture_proof(self, sid, capture_id, detected_category=None):
        with self.connect() as db:
            # A tray command must name the most recent capture this worker saw in this session.
            row = db.execute("""SELECT c.id,c.phase,c.success,c.recognition,c.photo,s.declared_category
                FROM command c JOIN session s ON c.session=s.id
                WHERE c.session=? AND c.kind='capture' AND NOT EXISTS (
                    SELECT 1 FROM command newer WHERE newer.session=c.session AND newer.rowid>c.rowid
                        AND newer.kind IN ('open_intake','end_intake'))
                ORDER BY c.rowid DESC LIMIT 1""", (sid,)).fetchone()
        if not row or row["id"] != capture_id or row["phase"] != "done" or not row["success"] or not row["recognition"]:
            return None
        result = json.loads(row["recognition"])
        label = result.get("label")
        expected = row["declared_category"] or detected_category
        if (result.get("model_version") == "bin_item_v2" and
                label in ("computer_mouse", "phone_charger") and label == expected and
                (detected_category is None or label == detected_category)):
            return dict(row, detected_category=label)
        return None

    def matched_capture(self, sid, capture_id):
        return self.capture_proof(sid, capture_id) is not None

    def recover(self):
        with self.connect() as db:
            # An interrupted work item is uncertain. Retain the separate home flag.
            db.execute("UPDATE command SET phase='report',success=0 WHERE phase='running'")
            db.execute("UPDATE command SET phase='report',success=0,drop_outcome='uncertain' WHERE phase='mouse_moving'")
            db.execute("UPDATE clearance_command SET success=0 WHERE success IS NULL")
            db.execute("UPDATE session SET state='aborting' WHERE state='verifying' AND deadline>?",
                       (time.time(),))

    def outstanding(self):
        with self.connect() as db:
            return db.execute("SELECT * FROM command WHERE phase='report' LIMIT 1").fetchone()

    def reported(self, job):
        with self.connect() as db:
            db.execute("UPDATE command SET photo=NULL WHERE session=? AND phase='done' AND kind='capture' AND photo IS NOT NULL",
                       (job["session"],))
            retain_before = (job["kind"] == "capture" and job["success"] and job["recognition"]
                             and json.loads(job["recognition"]).get("label") == "computer_mouse")
            db.execute("UPDATE command SET phase='done',photo=CASE WHEN ? THEN photo END WHERE id=?",
                       (bool(retain_before), job["id"]))

    def cleanup(self):
        with self.connect() as db:
            # Remote sessions/commands cannot be valid after their evidence deadline.
            before = time.time() - 86400
            db.execute("DELETE FROM kv WHERE key GLOB 'd26home:*' AND value<?", (int(before),))
            db.execute("DELETE FROM clearance_command WHERE reported=1 AND created < ?", (before,))
            db.execute("DELETE FROM clearance_claim WHERE created < ?", (before,))
            db.execute("""DELETE FROM command WHERE phase='done' AND session IN
                          (SELECT id FROM session WHERE deadline < ?)""", (before,))
            db.execute("DELETE FROM session WHERE deadline < ? AND id NOT IN (SELECT session FROM command)",
                       (before,))

    def start_door(self, cid, task, kind):
        with self.connect() as db:
            return db.execute("INSERT OR IGNORE INTO clearance_command (id,task,kind,created) VALUES (?,?,?,?)",
                              (cid, task, kind, time.time())).rowcount == 1

    def start_boot_home(self, boot):
        # Persist before contacting the server. A restart after a refusal, outage or lost
        # acknowledgement must not reconsider a boot when the collector's task later ends.
        with self.connect() as db:
            return db.execute("INSERT OR IGNORE INTO kv(key,value) VALUES (?,?)",
                              ("d26home:" + boot, int(time.time()))).rowcount == 1

    def finish_door(self, cid, success):
        with self.connect() as db:
            db.execute("UPDATE clearance_command SET success=? WHERE id=?", (success, cid))

    def door_report(self):
        with self.connect() as db:
            return db.execute("""SELECT * FROM clearance_command WHERE reported=0 AND success IS NOT NULL
                                 ORDER BY created LIMIT 1""").fetchone()

    def acknowledge_door(self, cid):
        with self.connect() as db:
            db.execute("UPDATE clearance_command SET reported=1 WHERE id=?", (cid,))

    def new_claim(self):
        rid = str(uuid.uuid4())
        with self.connect() as db:
            db.execute("INSERT INTO clearance_claim VALUES (?,?)", (rid, time.time()))
        return rid

    def forget_claim(self, rid):
        with self.connect() as db:
            db.execute("DELETE FROM clearance_claim WHERE id=?", (rid,))

    def reconcile_claim(self, job):
        # Prove this installation sent the matching claim. A new/missing journal cannot
        # infer that another station never acted. Existing action records always take priority.
        with self.connect() as db:
            recorded = db.execute("""INSERT OR IGNORE INTO clearance_command (id,task,kind,created,success)
                       SELECT ?,?,?,?,0 WHERE EXISTS (SELECT 1 FROM clearance_claim WHERE id=?)""",
                       (job["id"], job["task_id"], job["kind"], time.time(), job.get("request_id"))).rowcount
            db.execute("DELETE FROM clearance_claim WHERE id=?", (job.get("request_id"),))
            return bool(recorded)


class Connection(sqlite3.Connection):
    def __init__(self, path):
        super().__init__(path, timeout=8)
        self.row_factory = sqlite3.Row
        self.execute("PRAGMA secure_delete=ON")
        self.execute("PRAGMA synchronous=FULL")

    def __exit__(self, *args):
        try:
            return super().__exit__(*args)
        finally:
            self.close()


class Station:
    def __init__(self, store, api, board, cameras, stop, dwell=5, stopping=None, recognizer=None,
                 tray_check=None, settle=0.8):
        self.store, self.api, self.board, self.cameras = store, api, board, cameras
        self.stop, self.dwell = stop, dwell
        self.stopping = stopping or stop.is_set
        self.recognizer = recognizer
        self.tray_check, self.settle = tray_check, settle
        self.lit_session = None
        self.intake_recovery_supported = True
        self.light_renew_at = 0

    def light_on(self, sid):
        self.lit_session = sid
        self.board.set_tray_light(True)
        self.light_renew_at = time.monotonic() + 12

    def light_off(self):
        if self.lit_session is None:
            return
        self.lit_session = None
        try:
            self.board.set_tray_light(False)
        except HardwareError as exc:
            # The firmware also expires its light lease after a USB loss or host crash.
            LOG.warning("Tray light off not acknowledged: %s", exc)

    def verify(self, payload):
        match = QR.fullmatch(payload or "")
        if not match:
            return
        sid = match[1]
        s = self.store.start(sid)
        if s["state"] != "verifying":
            return
        if not self.board.intake_ready():
            raise HardwareError("Green D33 not ready; waiting before consuming the customer QR")
        try:
            response = self.api.post("verify_intake", qr_payload=payload, request_id=s["request"])
        except Unavailable:
            # The server may already have consumed the QR (the app then hides it).
            # Recover by IDs without persisting a bearer token or needing a second scan.
            self.store.state(sid, "aborting", time.time() + 300)
            raise
        except Refused as exc:
            if str(exc) in ("expired", "already_used", "invalid_qr", "session_unavailable", "session_closed"):
                self.store.state(sid, "done")
            raise
        if response.get("qr_session_id") != sid:
            raise Unavailable("verification session mismatch")
        if response.get("recovery_action") == "abort_then_new_qr":
            self.store.state(sid, "aborting")
            return
        end = deadline(response.get("evidence_deadline"))
        if response.get("code") != "verified" or response.get("actuate") is not True or end <= time.time():
            self.store.state(sid, "done")
            return
        self.store.activate(sid, end, response.get("declared_category"))
        LOG.info("Customer QR verified. Waiting for the intake opening command.")
        try:
            self.board.beep_verified_qr(sid)
        except HardwareError as exc:
            LOG.warning("QR confirmation sound not acknowledged: %s", exc)

    def restore_home(self):
        generation = self.board.send("b")
        self.store.home(False)
        return generation

    def dispatch(self, sid, job, session_deadline):
        cid, kind = job.get("id"), job.get("kind")
        if not isinstance(cid, str) or not re.fullmatch(UUID, cid) or kind not in (
                "open_intake", "capture", "end_intake", "open_tray"):
            raise Unavailable("malformed station command")
        expires = min(deadline(job.get("expires_at")), session_deadline)
        if not self.store.begin(cid, sid, kind):
            return
        photo, recognition, success, drop_outcome, cycle_confirmed = None, None, False, None, None
        keep_light = False
        try:
            if expires <= time.time() or self.stopping():
                raise HardwareError("Command expired before execution")
            if kind in ("open_intake", "end_intake"):
                self.light_off()
                self.board.move_intake(cid, "OPEN" if kind == "open_intake" else "CLOSE")
            elif kind == "capture":
                self.board.move_intake(cid, "CLOSE")
                if expires <= time.time() or self.stopping() or not self.board.intake_closed_for(cid):
                    raise HardwareError("Intake not ready for capture")
                light_confirmed = False
                try:
                    self.light_on(sid)
                    light_confirmed = True
                except HardwareError:
                    LOG.warning("Tray light was not acknowledged; trying the camera under available light")
                if expires <= time.time() or self.stopping() or not self.board.intake_closed_for(cid):
                    raise HardwareError("Intake not ready after light request")
                photo = self.cameras.capture()
                if not self.board.intake_closed_for(cid):
                    raise HardwareError("Intake state changed during capture")
                if self.recognizer is not None:
                    try:
                        recognition = self.recognizer.predict_jpeg(base64.b64decode(photo, validate=True))
                        LOG.info("Tray photo check: %s (%s)", recognition["label"], recognition["model_version"])
                    except Exception as exc:
                        # Preserve the image for a retake; an unscored capture never authorizes a tip.
                        recognition = None
                        LOG.warning("Tray photo could not be classified (%s)", type(exc).__name__)
                if expires <= time.time():
                    raise HardwareError("Capture expired")
                session = self.store.session(sid)
                keep_light = bool(light_confirmed and recognition and session and
                                  recognition["label"] in ("computer_mouse", "phone_charger") and
                                  session["declared_category"] in (None, recognition["label"]))
            else:
                proof = self.store.capture_proof(sid, job.get("capture_id"), job.get("detected_category"))
                if proof is None:
                    raise HardwareError("Tray command has no matching local capture")
                if not self.board.intake_closed_for(proof["id"]):
                    raise HardwareError("Capture no longer has a matching closed intake")
                # Also restores illumination if the board restarted while the user was deciding.
                self.light_on(sid)
                if expires - time.time() <= self.dwell + 2 * ACK_TIMEOUT + 0.5:
                    raise HardwareError("Insufficient time for tray tip, five-second hold and home")
                # Commit recovery intent BEFORE sending the physical command. A lost response
                # or process crash can repeat a home request, never the tip request.
                is_mouse = proof["detected_category"] == "computer_mouse"
                self.store.arm_tray(cid, proof["id"] if is_mouse else None)
                if is_mouse:
                    drop_outcome = "uncertain"
                try:
                    if expires <= time.time() or self.stopping():
                        raise HardwareError("Tray command expired")
                    tip_generation = self.board.tip_sealed_tray(proof["id"])
                    time.sleep(self.dwell)
                finally:
                    home_generation = self.restore_home()
                if expires <= time.time():
                    raise HardwareError("Tray deadline elapsed before home confirmation")
                if tip_generation is None or tip_generation != home_generation:
                    raise HardwareError("ESP32 restarted or reconnected during the tray cycle")
                if is_mouse:
                    # Acked tip, dwell and return. The later photo has its own outcome.
                    cycle_confirmed = True
                if is_mouse and not self.stop.wait(self.settle) and not self.stopping():
                    try:
                        photo = self.cameras.capture()
                        if self.tray_check is not None and time.time() < expires:
                            drop_outcome = self.tray_check.classify(proof["photo"], photo)
                    except Exception as exc:
                        # Camera failures leave the image result uncertain. Motor ACKs remain independent.
                        LOG.warning("Post-return tray check unavailable (%s)", type(exc).__name__)
                    LOG.info("Post-return mouse check: %s", drop_outcome)
            success = True
        except HardwareError as exc:
            LOG.warning("%s failed: %s", kind, exc)
        finally:
            if not keep_light:
                self.light_off()
            self.store.result(cid, success, photo if success else None, recognition if success else None,
                              drop_outcome, cycle_confirmed)
        return kind == "open_intake"

    def review_photo(self, session):
        sid = session["id"]
        payload = self.cameras.current_qr()
        match = QR.fullmatch(payload or "")
        if match and match[1] != sid:
            self.verify(payload)
            if self.store.session(sid)["state"] != "review_photo":
                return
        try:
            reply = self.api.post("mouse_rephoto_claim", qr_session_id=sid)
        except Refused as exc:
            if str(exc) in ("unverified_session", "session_closed", "recheck_unavailable", "command_expired"):
                self.store.state(sid, "done")
                return
            raise
        job = reply.get("command")
        if job is None:
            return
        if not isinstance(job, dict) or not isinstance(job.get("id"), str) or not re.fullmatch(UUID, job["id"]):
            raise Unavailable("Malformed review photo command")
        cid = job["id"]
        expires = min(session["deadline"], deadline(job.get("expires_at")))
        if not self.store.begin(cid, sid, "review_photo"):
            return
        photo = None
        try:
            if time.time() < expires and not self.stopping():
                self.light_on(sid)
                photo = self.cameras.capture()
                if time.time() >= expires or self.stopping():
                    photo = None
        except HardwareError:
            LOG.warning("Review photo could not be captured")
        finally:
            self.light_off()
            self.store.result(cid, photo is not None, photo)

    def step(self):
        job = self.store.outstanding()
        if self.store.needs_home():
            try:
                self.restore_home()
            except HardwareError:
                if not job:
                    raise
                # Still notify the app about the unsuccessful/uncertain operation.
                # Keep homing recovery pending and block all new commands meanwhile.
                LOG.warning("Tray home is unconfirmed; retrying when COM reconnects")
        if job:
            fields = {"qr_session_id": job["session"], "command_id": job["id"], "success": bool(job["success"])}
            if job["photo"]:
                fields["photo_base64"] = job["photo"]
                if job["recognition"]:
                    fields["recognition"] = json.loads(job["recognition"])
            acknowledged = False
            action = "station_result"
            receipt = {}
            if job["drop_outcome"]:
                action = "mouse_drop_result"
                fields.pop("success")
                fields.update(capture_id=job["capture_id"], outcome=job["drop_outcome"])
                if job["cycle_confirmed"] is not None:
                    fields["cycle_confirmed"] = bool(job["cycle_confirmed"])
            elif job["kind"] == "review_photo":
                action = "mouse_rephoto_result"
                fields.pop("success")
            try:
                receipt = self.api.post(action, **fields)
                acknowledged = True
            except Refused as exc:
                if action == "mouse_drop_result" and fields.get("photo_base64") and str(exc) == "invalid_photo":
                    # An explicit invalid-photo response confirms that submission did not commit.
                    # Preserve the attempted movement and report it for review without the bad frame.
                    self.store.result(job["id"], bool(job["success"]), drop_outcome="uncertain")
                    LOG.warning("Remote rejected the after photo; reporting mouse disposal for review")
                    return
                if action == "station_result" and fields.get("photo_base64") and str(exc) in ("invalid_photo", "invalid_result", "invalid_recognition", "invalid_body"):
                    self.light_off()
                    self.store.result(job["id"], False)
                    LOG.warning("Remote rejected the photo. Reporting capture failure.")
                    return
                if action == "mouse_rephoto_result" and fields.get("photo_base64") and str(exc) == "invalid_photo":
                    self.store.result(job["id"], False)
                    return
                if str(exc) not in ("session_closed", "command_expired", "command_closed", "command_mismatch", "invalid_result",
                                     "command_unavailable", "invalid_command", "result_conflict", "recheck_unavailable",
                                     "unclaimed_command", "unverified_session"):
                    raise
                LOG.warning("Result no longer accepted (%s); physical command will not be repeated.", exc)
                self.light_off()
            until = deadline(receipt.get("rephoto_until"))
            if action == "mouse_drop_result" and receipt.get("stage") == "mouse_pending" and until > time.time():
                self.store.state(job["session"], "review_photo", until)
            elif job["kind"] in ("open_tray", "review_photo"):
                self.store.state(job["session"], "done")
            elif job["kind"] == "end_intake" and acknowledged and job["success"]:
                self.store.state(job["session"], "done")
            self.store.reported(job)
            if acknowledged:
                LOG.info("Reported %s: %s", job["kind"], "success" if job["success"] else "failed")
            return
        session = self.store.active()
        if self.lit_session and (not session or session["id"] != self.lit_session or session["state"] != "active"):
            self.light_off()
        if not session:
            payload = self.cameras.current_qr()
            if QR.fullmatch(payload or ""):
                self.verify(payload)
                if self.store.active():
                    return True
            if self.intake_recovery_supported and self.board.intake_ready() and not self.stopping():
                return self.poll_intake_recovery()
            return
        sid = session["id"]
        if session["state"] == "review_photo":
            self.review_photo(session)
            return
        if session["state"] == "aborting":
            try:
                self.api.post("abort_session", qr_session_id=sid, request_id=session["request"])
            except Refused as exc:
                if str(exc) == "unverified_session":
                    # The original verify may never have arrived. The customer can present
                    # the still-valid QR again; keep its original request id for recovery.
                    self.store.state(sid, "verifying", time.time() + 120)
                    return
                if str(exc) not in ("session_closed", "disposal_already_recorded"):
                    raise
            self.store.state(sid, "done")
            LOG.info("QR recovery completed. Generate a new QR.")
            return
        try:
            response = self.api.post("station_claim", qr_session_id=sid)
        except Refused as exc:
            if str(exc) in ("session_closed", "unverified_session"):
                self.store.state(sid, "done")
            self.light_off()
            raise
        job = response.get("command")
        if isinstance(job, dict):
            end = deadline(response.get("evidence_deadline")) or session["deadline"]
            if end > session["deadline"]:
                self.store.state(sid, "active", end)
            return self.dispatch(sid, job, end)
        elif self.lit_session == sid and time.monotonic() >= self.light_renew_at:
            self.light_on(sid)

    def poll_intake_recovery(self):
        try:
            response = self.api.post("intake_recovery_claim")
        except Refused as exc:
            if str(exc) != "invalid_action":
                raise
            self.intake_recovery_supported = False
            return
        job, sid = response.get("command"), response.get("qr_session_id")
        if job is None:
            return
        if (not isinstance(sid, str) or not re.fullmatch(UUID, sid) or
                not isinstance(job, dict) or job.get("kind") not in ("open_intake", "end_intake")):
            raise Unavailable("malformed intake recovery command")
        return self.dispatch(sid, job, deadline(job.get("expires_at")))


class Clearance:
    """A card authorizes only its own cloud task, on this USB connection, for its short tap window."""
    def __init__(self, store, api, board, stopping):
        self.store, self.api, self.board, self.stopping = store, api, board, stopping
        self.pending_scan = self.authorized = None
        self.next_poll = 0

    def check_boot_home(self, session):
        boot = session[0]
        allow_until = None
        reason = "already checked"
        if self.store.start_boot_home(boot):
            requested = time.monotonic()
            try:
                decision = self.api.post("boot_home", boot_id=boot)
                now = time.monotonic()
                remaining = deadline(decision.get("expires_at")) - time.time()
                reason = "no valid idle authorization"
                if (decision.get("ok") is True and decision.get("boot_id") == boot and decision.get("allow_home") is True
                        and decision.get("reason") == "idle" and remaining > 0 and now - requested < 3):
                    allow_until = min(requested + 3, now + remaining)
                elif decision.get("allow_home") is False:
                    reason = decision.get("reason") or "not authorized"
            except (Unavailable, Refused) as exc:
                reason = str(exc)
        if self.stopping():
            allow_until = None
            reason = "station stopping"
        try:
            self.board.decide_boot_home(session, allow_until)
        except HardwareError as exc:
            LOG.warning("Black D26 startup decision unconfirmed: %s", exc)
            return
        if allow_until is not None:
            LOG.info("Black D26 startup close target acknowledged")
        else:
            LOG.info("Black D26 startup close skipped: %s", reason)

    @staticmethod
    def validate_job(job):
        cid, task, kind = job.get("id"), job.get("task_id"), job.get("kind")
        if not all(isinstance(i, str) and re.fullmatch(UUID, i) for i in (cid, task)) or kind not in (
                "open_door", "close_door"):
            raise Unavailable("Malformed collection door command")
        return cid, task, kind

    def dispatch(self, job, session):
        cid, task, kind = self.validate_job(job)
        if not self.store.start_door(cid, task, kind):
            return
        success = False
        try:
            expires = deadline(job.get("expires_at"))
            if self.stopping() or expires - time.time() <= ACK_TIMEOUT + 0.5:
                raise HardwareError("Collection door command expired or station stopping")
            if kind == "open_door":
                allowed, self.authorized = self.authorized, None
                if not allowed or allowed[0] != task:
                    raise HardwareError("No matching fresh authorized tap on this station")
                self.board.send_door(cid, "OPEN", session, allowed[1])
            else:
                self.authorized = None
                self.board.send_door(cid, "CLOSE", session)
            success = time.time() < expires
        except HardwareError as exc:
            LOG.warning("%s unconfirmed: %s", kind, exc)
        finally:
            self.store.finish_door(cid, success)

    def step(self):
        result = self.store.door_report()
        if result:
            try:
                self.api.post("clearance_result", command_id=result["id"], task_id=result["task"],
                              success=bool(result["success"]))
                LOG.info("Reported %s: servo target %s", result["kind"], "acknowledged" if result["success"] else "unconfirmed")
            except Refused as exc:
                # A terminal command can no longer be applied or replayed.
                if str(exc) not in ("command_expired", "command_closed", "command_mismatch", "command_unavailable",
                                    "invalid_command", "result_conflict", "unclaimed_command", "superseded_command",
                                    "task_closed"):
                    raise
                LOG.warning("Collection command result is terminal: %s", exc)
            self.store.acknowledge_door(result["id"])
            return
        session = self.board.door_session()
        if not session or self.stopping():
            self.pending_scan = self.authorized = None
            return
        home_offer = self.board.take_boot_home_offer()
        if home_offer:
            self.check_boot_home(home_offer)
        new_card = self.board.take_card()
        if new_card:
            self.pending_scan = new_card, str(uuid.uuid4())
            self.authorized = None
        if self.pending_scan:
            card, rid = self.pending_scan
            if self.board.tap_current(card):
                try:
                    answer = self.api.post("clearance_scan", uid=card.uid, request_id=rid)
                except Refused as exc:
                    self.pending_scan = None
                    if str(exc) != "card_denied":
                        raise
                    LOG.info("Collection card denied; door unchanged")
                    return
                task = answer.get("task_id")
                if not isinstance(task, str) or not re.fullmatch(UUID, task):
                    self.pending_scan = None
                    raise Unavailable("Collection scan response missing task")
                self.authorized = task, card
                self.next_poll = 0
                LOG.info("Collection card accepted for assigned task")
            self.pending_scan = None
        if self.authorized and not self.board.tap_current(self.authorized[1]):
            self.authorized = None
        if time.monotonic() >= self.next_poll:
            self.next_poll = time.monotonic() + 6
            rid = self.store.new_claim()
            response = self.api.post("clearance_claim", request_id=rid)
            job, unknown = response.get("command"), response.get("unconfirmed_command")
            if unknown is not None and job is not None:
                raise Unavailable("Ambiguous collection claim response")
            if isinstance(job, dict):
                self.dispatch(job, session)
            elif isinstance(unknown, dict):
                self.validate_job(unknown)
                if self.store.reconcile_claim(unknown):
                    LOG.info("Recovered expired claim with no local motor attempt; reporting unconfirmed")
            self.store.forget_claim(rid)


def telemetry_loop(store, api, board, stop, empty, full, interval):
    last_heartbeat = float("-inf")
    while not stop.is_set():
        contact, sample = board.sample()
        try:
            if sample:
                sampled, cm = sample
                pct = fill_percent(cm, empty, full)
                api.post("telemetry", sequence=store.sequence(), distance_cm=cm,
                         fill_level=pct, sampled_at=utc_iso(sampled))
                LOG.info("Distance %.1f cm -> fill %.1f%%", cm, pct)
                last_heartbeat = time.monotonic()
            elif contact and time.monotonic() - last_heartbeat >= 30:
                api.post("heartbeat")
                LOG.info("Serial alive; waiting for valid distance readings")
                last_heartbeat = time.monotonic()
        except (Unavailable, Refused) as exc:
            LOG.warning("Telemetry: %s", exc)
        stop.wait(interval if sample else 1)


def parse_settings(argv):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", type=Path, help="Private JSON config outside the repository")
    parser.add_argument("--port", default=None)
    for side in ("front", "inner"):
        parser.add_argument("--" + side, type=int)
    for key in ("empty-cm", "full-cm", "interval"):
        parser.add_argument("--" + key, type=float)
    parser.add_argument("--telemetry-only", action="store_true")
    parser.add_argument("--read-card", action="store_true", help="Read one UID locally using v2 firmware")
    parser.add_argument("--preview", action="store_true", help="Inspect both camera roles locally, q to quit")
    args = parser.parse_args(argv)
    cfg = json.loads(args.config.read_text(encoding="utf-8-sig")) if args.config else {}
    cfg.update({k: v for k, v in vars(args).items() if k not in ("config", "preview", "telemetry_only") and v is not None})
    cfg.setdefault("port", "COM7")
    if args.read_card:
        return cfg, "read-card"
    cfg.setdefault("interval", 10)
    full_mode = not args.telemetry_only or args.preview
    if full_mode and (type(cfg.get("front")) is not int or type(cfg.get("inner")) is not int
                      or min(cfg["front"], cfg["inner"]) < 0 or cfg["front"] == cfg["inner"]):
        parser.error("Set two distinct camera indices using --front N --inner M")
    if args.preview:
        return cfg, "preview"
    cfg["url"] = os.getenv("ECOCYCLE_SUPABASE_URL") or cfg.get("url", "")
    cfg["device_token"] = os.getenv("ECOCYCLE_DEVICE_TOKEN") or cfg.get("device_token", "")
    url = parse.urlsplit(cfg["url"])
    local = url.scheme == "http" and url.hostname in ("localhost", "127.0.0.1", "::1")
    if not (url.scheme == "https" or local) or not url.hostname or url.username or url.password or url.path not in ("", "/") or url.query or url.fragment:
        parser.error("Set ECOCYCLE_SUPABASE_URL or config url to the Supabase HTTPS origin")
    if not TOKEN.fullmatch(cfg["device_token"]):
        parser.error("Set ECOCYCLE_DEVICE_TOKEN or config device_token to the bin's device credential")
    if not all(isinstance(cfg.get(k), (int, float)) for k in ("empty_cm", "full_cm", "interval")):
        parser.error("Set measured --empty-cm and --full-cm")
    fill_percent(0, cfg["empty_cm"], cfg["full_cm"])
    if not 5 <= cfg["interval"] <= 60:
        parser.error("Telemetry interval must be 5..60 seconds")
    if cfg.get("stop_file") and not Path(cfg["stop_file"]).is_absolute():
        parser.error("stop_file must be an absolute path outside the repository")
    return cfg, "full" if full_mode else "telemetry"


def read_card(port):
    stop = threading.Event()
    board = Board(port, stop)
    thread = threading.Thread(target=board.run, daemon=True)
    thread.start()
    try:
        print(f"Checking D26 V2 firmware on {port}. Wait before tapping a card.", flush=True)
        with board.lock:
            if not board.lock.wait_for(board.door_ready, timeout=10):
                raise HardwareError("V2 firmware not detected within 10 s. Verify COM, firmware and USB connection.")
            board.take_card()  # Only the operator's next tap can enroll a UID.
            boot, generation = board.boot, board.generation
            print("V2 confirmed. Tap one card on the RFID reader within 30 s.", flush=True)
            board.lock.wait_for(lambda: board.card is not None or board.generation != generation or
                               board.connection is None, timeout=30)
            card = board.take_card()
            if not card or card.boot != boot or card.generation != generation:
                raise HardwareError("No valid RFID UID received. Remove the card, check the reader and try again.")
            print(f"Card UID: {card.uid}", flush=True)
    finally:
        stop.set()
        thread.join(1.5)


def main(argv=None):
    cfg, mode = parse_settings(argv)
    if mode == "read-card":
        import serial
        read_card(cfg["port"])
        return
    if mode == "preview":
        preview(cfg["front"], cfg["inner"])
        return
    import serial  # fail visibly before spawning workers if the dependency is absent
    if mode == "full":
        import cv2
    identity = cfg["url"].rstrip("/") + "|" + cfg["device_token"].split(".")[0]
    folder = Path(os.getenv("LOCALAPPDATA") or Path.home()) / "EcoCycle" / "station"
    folder.mkdir(parents=True, exist_ok=True)
    path = folder / (hashlib.sha256(identity.encode()).hexdigest()[:24] + ".sqlite3")
    with station_lock(path.with_suffix(".lock")):
        run(cfg, mode, Journal(path))


@contextmanager
def station_lock(path):
    # Released by the OS on process death, even if a homing job is in flight.
    with open(path, "a+b") as lock:
        lock.seek(0, 2)
        if lock.tell() == 0:
            lock.write(b"0")
            lock.flush()
        lock.seek(0)
        try:
            if sys.platform == "win32":
                import msvcrt
                msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
            else:
                import fcntl
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError as exc:
            raise HardwareError("Another station for this device is already running") from exc
        yield


def run(cfg, mode, store):
    store.cleanup()
    api = API(cfg["url"], cfg["device_token"])
    stop = threading.Event()
    stop_file = Path(cfg["stop_file"]) if cfg.get("stop_file") else None
    def stopping():
        return stop.is_set() or (stop_file is not None and stop_file.exists())
    if stopping():
        return
    board = Board(cfg["port"], stop)
    def worker(fn, *params):
        def guarded():
            try:
                fn(*params)
            except Exception:
                LOG.exception("Station worker stopped")
                stop.set()
        t = threading.Thread(target=guarded, daemon=True)
        t.start()
        return t
    threads = [worker(board.run),
               worker(telemetry_loop, store, api, board, stop, cfg["empty_cm"], cfg["full_cm"], cfg["interval"])]
    station = None
    try:
        if mode == "telemetry":
            while not stopping():
                stop.wait(0.5)
            return
        preview_file = stop_file.with_name(stop_file.name + ".preview") if stop_file else None
        cams = Cameras(cfg["front"], cfg["inner"], stop, QR, preview_file=preview_file)
        threads.append(worker(cams.scan))
        from tray_check import TrayCheck, reference_path
        tray_check = None
        try:
            tray_check = TrayCheck.load(reference_path(cfg), cfg["inner"])
            LOG.info("Mouse post-return empty reference ready (%s)", tray_check.site)
        except (OSError, ValueError, KeyError) as exc:
            LOG.warning("Mouse photo verification requires empty-tray calibration (%s)",
                        type(exc).__name__)
        recognizer = None
        try:
            from item_recognition import ItemRecognizer
            focus_item = tray_check.focus_item if tray_check and tray_check.site == "installed" else None
            recognizer = ItemRecognizer(
                focus_item=focus_item,
                inspect_tray=tray_check.inspect if focus_item else None,
            )
            LOG.info("Tray item recognition ready%s", " with focused retry" if focus_item else "")
        except Exception as exc:
            LOG.error("Tray item recognition unavailable (%s); check model installation", type(exc).__name__)
        station = Station(store, api, board, cams, stop, stopping=stopping,
                          recognizer=recognizer, tray_check=tray_check)
        clearance = Clearance(store, api, board, stopping)
        store.recover()
        while not stopping():
            try:
                # No claim on behalf of a disconnected physical board. Keep recovering
                # any previously acknowledged/uncertain command even after disconnect.
                # Verify, claim, and report a door opening before the normal
                # poll delay. Bound the burst so collection still gets a turn.
                for _ in range(3):
                    if stopping() or not (board.sample()[0] or store.outstanding() or store.needs_home()):
                        break
                    if not station.step():
                        break
            except (Unavailable, Refused, HardwareError) as exc:
                LOG.warning("Station: %s", exc)
            try:
                if not stopping():
                    clearance.step()
            except (Unavailable, Refused, HardwareError) as exc:
                LOG.warning("Collection: %s", exc)
            for _ in range(4):
                if stopping():
                    break
                stop.wait(0.5)
    finally:
        if station:
            station.light_off()
        stop.set()
        for thread in threads:
            thread.join(1)


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    try:
        main()
    except KeyboardInterrupt:
        pass
    except (ValueError, OSError, HardwareError, ModuleNotFoundError) as exc:
        sys.exit(str(exc))
