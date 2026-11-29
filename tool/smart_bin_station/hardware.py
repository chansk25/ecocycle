"""USB hardware for the EcoCycle Windows station. Optional libraries load on use."""
import base64
from collections import deque
from concurrent.futures import Future, TimeoutError as FutureTimeout
import logging
import math
from pathlib import Path
import queue
import re
import statistics
import sys
import threading
import time
from typing import NamedTuple


LOG = logging.getLogger("station")
DISTANCE = re.compile(r"Distance: (\d+(?:\.\d+)?) cm")
ACKS = {"t": "Blue tray D25 servo command: 0", "b": "Blue tray D25 servo command: 200"}
DOOR_BOOT = re.compile(r"D26 V2 ([A-P]{16})")
DOOR_HOME = re.compile(r"D26 HOME ([A-P]{16})")
DOOR_UID = re.compile(r"D26 UID ([A-P]{16}) ([A-P]{16}) ([0-9A-F]{8}(?:[0-9A-F]{6}){0,2})")
INTAKE_STATE = re.compile(r"D33 V1 ([A-P]{16}) (UNKNOWN|MOVING|OPEN|CLOSED)(?: ([A-P]{32}))?")
ACK_TIMEOUT = 2.5
INTAKE_CONFIRM_TIMEOUT = 5


class CardTap(NamedTuple):
    uid: str
    tap: str
    boot: str
    generation: int
    when: float


class HardwareError(Exception):
    pass


def wire_id(value):
    if not isinstance(value, str) or not re.fullmatch(r"[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}", value):
        raise HardwareError("Invalid command id")
    return value.replace("-", "").translate(str.maketrans("0123456789abcdef", "ABCDEFGHIJKLMNOP"))


class Board:
    def __init__(self, port, stop):
        self.port, self.stop = port, stop
        self.lock = threading.Condition()
        self.connection = None
        self.generation = 0
        self.last_contact = float("-inf")
        self.readings = deque(maxlen=5)
        self.observed_ack = None
        self.expected_replies = ()
        self.boot = None
        self.boot_seen = float("-inf")
        self.card = None
        self.latest_tap = None
        self.home_offer_seen = float("-inf")
        self.home_offer_taken = False
        self.buzzer_available = False
        self.tray_light_available = False
        self.warned_legacy_light = False
        self.intake_seen = float("-inf")
        self.intake_state = self.intake_id = None

    def run(self):
        import serial
        while not self.stop.is_set():
            try:
                conn = serial.Serial(port=None, baudrate=115200, timeout=0.25, write_timeout=1)
                conn.dtr = conn.rts = False
                conn.port = self.port
                with conn:
                    with self.lock:
                        self.connection = conn
                        self.generation += 1
                        self.clear_door()
                        self.readings.clear()
                    LOG.info("Serial connected on %s", self.port)
                    while not self.stop.is_set():
                        line = conn.readline(512).decode("ascii", errors="replace").strip()
                        if line:
                            self.receive(line)
            except (OSError, serial.SerialException):
                LOG.warning("Cannot use %s. Check USB and close Arduino Serial Monitor.", self.port)
            finally:
                with self.lock:
                    self.connection = None
                    self.clear_door()
                    self.last_contact = float("-inf")
                    self.readings.clear()
                    self.lock.notify_all()
            self.stop.wait(2)

    def receive(self, line):
        with self.lock:
            # Boot messages and startup servo echoes do not establish readiness.
            if line.startswith("Black door D26:") or line.startswith("rst:"):
                self.generation += 1
                self.clear_door()
                self.readings.clear()
                self.last_contact = float("-inf")
            match = DISTANCE.fullmatch(line)
            if match or line == "Distance: No echo":
                self.last_contact = time.monotonic()
                if match:
                    cm = float(match[1])
                    if math.isfinite(cm) and 2 <= cm <= 400:
                        self.readings.append((self.last_contact, time.time(), cm))
            boot = DOOR_BOOT.fullmatch(line)
            if boot:
                if boot[1] != self.boot:
                    self.generation += 1
                    self.clear_door()
                self.boot, self.boot_seen = boot[1], time.monotonic()
            intake = INTAKE_STATE.fullmatch(line)
            if intake and intake[1] == self.boot and ((intake[2] == "UNKNOWN") == (intake[3] is None)):
                self.intake_seen = time.monotonic()
                self.intake_state, self.intake_id = intake[2], intake[3]
            home = DOOR_HOME.fullmatch(line)
            if home and home[1] == self.boot:
                self.home_offer_seen = time.monotonic()
            if line == "D32 BUZZER V1" and not self.buzzer_available:
                self.buzzer_available = True
                LOG.info("Scan buzzer firmware ready on GPIO32")
            if line == "D27 LIGHT V1" and not self.tray_light_available:
                self.tray_light_available = True
                LOG.info("Tray light firmware ready on GPIO27")
            card = DOOR_UID.fullmatch(line)
            if card and self.door_ready() and card[1] == self.boot and card[2] != self.latest_tap:
                self.latest_tap = card[2]
                self.card = CardTap(card[3], card[2], card[1], self.generation, time.monotonic())
            if line in self.expected_replies:
                self.observed_ack = line
            self.lock.notify_all()

    def clear_door(self):
        self.boot = self.latest_tap = self.card = None
        self.boot_seen = float("-inf")
        self.home_offer_seen = float("-inf")
        self.home_offer_taken = False
        self.buzzer_available = False
        self.tray_light_available = False
        self.warned_legacy_light = False
        self.intake_seen = float("-inf")
        self.intake_state = self.intake_id = None

    def door_ready(self):
        with self.lock:
            return bool(self.connection and self.boot and time.monotonic() - self.boot_seen < 4)

    def door_session(self):
        with self.lock:
            return (self.boot, self.generation) if self.door_ready() else None

    def take_boot_home_offer(self):
        with self.lock:
            if (self.home_offer_taken or self.latest_tap or not self.door_ready()
                    or time.monotonic() - self.home_offer_seen >= 3):
                return None
            self.home_offer_taken = True
            return self.boot, self.generation

    def decide_boot_home(self, session, allow_until=None):
        with self.lock:
            if session != self.door_session() or self.latest_tap or not self.home_offer_taken:
                raise HardwareError("Boot changed or an RFID card was presented")
            now = time.monotonic()
            if allow_until is not None and (now >= allow_until or now - self.home_offer_seen >= 3):
                raise HardwareError("Startup homing authorization expired")
            action = "HOME" if allow_until is not None else "SKIP"
            self._exchange(f"{action} {self.boot}\n", f"D26 ACK {self.boot} {action}")

    def take_card(self):
        with self.lock:
            card, self.card = self.card, None
            return card if card and self.tap_current(card) else None

    def tap_current(self, card):
        with self.lock:
            return (self.door_ready() and self.boot == card.boot and self.generation == card.generation
                    and self.latest_tap == card.tap and time.monotonic() - card.when < 25)

    def sample(self):
        """Use only fresh actual measurements. UTC belongs to the last sensor frame."""
        with self.lock:
            now = time.monotonic()
            valid = [(sampled, cm) for observed, sampled, cm in self.readings if now - observed <= 6]
            contact = self.connection is not None and now - self.last_contact <= 5
            if not contact or len(valid) < 3:
                return contact, None
            return contact, (valid[-1][0], statistics.median(cm for _, cm in valid))

    def send(self, command):
        with self.lock:
            if command != "b":
                raise HardwareError("Tray tipping requires a sealed capture")
            if not self.connection or time.monotonic() - self.last_contact > 5:
                raise HardwareError("No recent ESP32 sensor frames")
            self._exchange(command, ACKS[command])
            return self.generation

    def intake_ready(self):
        with self.lock:
            return self.door_ready() and time.monotonic() - self.intake_seen < 4

    def beep_verified_qr(self, session_id):
        with self.lock:
            if not self.buzzer_available or not self.door_ready():
                return
            sid = wire_id(session_id)
            self._exchange(f"BEEP {self.boot} {sid} QR\n", f"D32 ACK {self.boot} {sid} QR")

    def move_intake(self, command_id, action):
        with self.lock:
            if not self.intake_ready() or action not in ("OPEN", "CLOSE"):
                raise HardwareError("Green D33 intake firmware unavailable")
            cid = wire_id(command_id)
            target = "OPEN" if action == "OPEN" else "CLOSED"
            self._exchange(
                f"INTAKE {self.boot} {cid} {action}\n",
                f"D33 ACK {self.boot} {cid} {action}",
                state_report=f"D33 V1 {self.boot} {target} {cid}",
                timeout=INTAKE_CONFIRM_TIMEOUT,
            )
            self.intake_state, self.intake_id = target, cid

    def intake_closed_for(self, capture_id):
        with self.lock:
            return self.intake_ready() and self.intake_state == "CLOSED" and self.intake_id == wire_id(capture_id)

    def tip_sealed_tray(self, capture_id):
        with self.lock:
            if not self.intake_closed_for(capture_id):
                raise HardwareError("The green door has no closed target for this capture")
            cid = wire_id(capture_id)
            self._exchange(f"TIP {self.boot} {cid}\n", f"D25 ACK {self.boot} {cid} TIP")
            return self.generation

    def set_tray_light(self, enabled):
        with self.lock:
            if not self.connection:
                raise HardwareError("Tray light serial connection unavailable")
            if not self.tray_light_available:
                # Existing stations can still take photos under their installed lighting.
                if enabled and not self.warned_legacy_light:
                    LOG.warning("Tray light firmware not advertised; using existing illumination")
                    self.warned_legacy_light = True
                return
            state = "ON" if enabled else "OFF"
            self._exchange(f"LIGHT {state}\n", f"D27 ACK {state}")

    def send_door(self, command_id, action, session, card=None):
        with self.lock:
            if not session or self.door_session() != session or action not in ("OPEN", "CLOSE"):
                raise HardwareError("Authenticated-door firmware unavailable")
            if action == "OPEN" and (card is None or not self.tap_current(card)):
                raise HardwareError("Card presentation is no longer current")
            # Use only uppercase A..P for both IDs. Legacy single-byte controls can never occur.
            cid = wire_id(command_id)
            message = f"DOOR {self.boot} {cid} {action}"
            if action == "OPEN":
                message += " " + card.tap
            self._exchange(message + "\n", f"D26 ACK {self.boot} {cid} {action}")

    def _exchange(self, wire, ack, *, state_report=None, timeout=None):
        generation = self.generation
        self.expected_replies = (ack,) if state_report is None else (ack, state_report)
        self.observed_ack = None
        try:
            self.connection.write(wire.encode("ascii"))
            self.lock.wait_for(
                lambda: self.observed_ack or self.connection is None or self.generation != generation,
                timeout=ACK_TIMEOUT if timeout is None else timeout,
            )
            if not self.connection or self.generation != generation or not self.observed_ack:
                raise HardwareError("Missing matching ESP32 acknowledgement")
        except OSError as error:
            raise HardwareError("ESP32 serial write failed") from error
        finally:
            self.expected_replies = ()


def open_camera(index, hd=False):
    import cv2
    backend = cv2.CAP_DSHOW if sys.platform == "win32" else cv2.CAP_ANY
    cap = cv2.VideoCapture(index, backend)
    if not cap.isOpened():
        cap.release()
        raise HardwareError(f"Cannot open camera {index}. Check index and close other camera apps.")
    cap.set(cv2.CAP_PROP_FOURCC, cv2.VideoWriter_fourcc(*"MJPG"))
    cap.set(cv2.CAP_PROP_FRAME_WIDTH, 1280 if hd else 640)
    cap.set(cv2.CAP_PROP_FRAME_HEIGHT, 720 if hd else 480)
    cap.set(cv2.CAP_PROP_FPS, 15)
    return cap


class FrontQrReader:
    NO_OUTLINE = "no QR outline"
    UNREADABLE = "QR outline visible but unreadable"
    UNRELATED = "unrelated QR decoded"
    DISPOSAL = "EcoCycle disposal QR decoded"

    def __init__(self, pattern):
        import cv2
        self.pattern = pattern
        self.opencv = cv2.QRCodeDetector()
        try:
            import zxingcpp
        except ImportError:
            zxingcpp = None
        self.zxing = zxingcpp
        self.last_status = None
        self.reported = {}

    def decode(self, frame):
        import cv2
        gray = cv2.cvtColor(frame, cv2.COLOR_BGR2GRAY)
        outline = False
        if self.zxing is not None:
            symbols = self.zxing.read_barcodes(gray, formats=self.zxing.BarcodeFormat.QRCode,
                                              return_errors=True)
            other = False
            for symbol in symbols:
                outline = True
                if symbol.valid:
                    raw = symbol.bytes
                    if raw.isascii():
                        value = raw.decode("ascii")
                        if self.pattern.fullmatch(value):
                            return self.DISPOSAL, value
                    other = True
            if other:
                return self.UNRELATED, None
        try:
            value, points, _ = self.opencv.detectAndDecode(gray)
        except UnicodeDecodeError:
            return self.UNRELATED, None
        except cv2.error:  # An incomplete symbol can fail perspective correction.
            return self.UNREADABLE if outline else self.NO_OUTLINE, None
        if value:
            if self.pattern.fullmatch(value):
                return self.DISPOSAL, value
            return self.UNRELATED, None
        return self.UNREADABLE if outline or points is not None else self.NO_OUTLINE, None

    def report(self, status):
        now = time.monotonic()
        interval = 45 if status == self.last_status else 8
        if now - self.reported.get(status, float("-inf")) >= interval:
            LOG.info("Front QR: %s", status)
            self.last_status = status
            self.reported[status] = now


class AlignmentView:
    """Operator-controlled, local-only front view. The reader works without a GUI."""
    title = "EcoCycle front camera - Q or Esc to close"

    def __init__(self, marker):
        self.marker = Path(marker) if marker else None
        self.visible = False
        self.disabled = False

    def hide(self):
        if self.visible:
            import cv2
            try:
                cv2.destroyWindow(self.title)
                cv2.waitKey(1)
            except cv2.error:
                pass
            self.visible = False

    def disable(self):
        self.hide()
        try:
            self.marker.unlink(missing_ok=True)
        except OSError:
            self.disabled = True

    def update(self, frame, status):
        if self.marker is None:
            return
        import cv2
        try:
            if not self.marker.exists():
                self.hide()
                self.disabled = False
                return
            if self.disabled:
                return
            if self.visible and cv2.getWindowProperty(self.title, cv2.WND_PROP_VISIBLE) < 1:
                self.disable()
                return
            height, width = frame.shape[:2]
            scale = min(1, 800 / width)
            view = cv2.resize(frame, (round(width * scale), round(height * scale)))
            cv2.rectangle(view, (0, 0), (view.shape[1], 34), (32, 32, 32), cv2.FILLED)
            cv2.putText(view, status, (12, 24), cv2.FONT_HERSHEY_SIMPLEX, 0.65, (255, 255, 255), 1)
            cv2.imshow(self.title, view)
            self.visible = True
            if cv2.waitKey(1) & 255 in (27, ord("q"), ord("Q")):
                self.disable()
        except (cv2.error, OSError):
            LOG.warning("Front alignment window closed; camera scanning continues")
            self.disable()


def jpeg_base64(frame):
    import cv2
    height, width = frame.shape[:2]
    scale = min(1.0, 800 / max(height, width))
    if scale < 1:
        frame = cv2.resize(frame, (max(1, round(width * scale)), max(1, round(height * scale))),
                           interpolation=cv2.INTER_AREA)
    for quality in (85, 65, 45):
        ok, encoded = cv2.imencode(".jpg", frame, [cv2.IMWRITE_JPEG_QUALITY, quality])
        if ok and len(encoded) <= 256 * 1024:
            return base64.b64encode(encoded.tobytes()).decode("ascii")
    raise HardwareError("Tray camera could not produce a bounded JPEG")


def capture_inner(index, stop=None):
    cap = open_camera(index)
    try:
        for _ in range(6):  # Allow auto-exposure to settle before encoding.
            ok, frame = cap.read()
            if not ok or (stop is not None and stop.is_set()):
                raise HardwareError("Inner camera returned no frame")
        return jpeg_base64(frame)
    finally:
        cap.release()


class Cameras:
    def __init__(self, front, inner, stop, qr_pattern, preview_file=None):
        self.front, self.inner, self.stop = front, inner, stop
        self.qr_pattern = qr_pattern
        self.lock = threading.Lock()
        self.qr = None
        self.requests = queue.Queue(maxsize=1)
        self.alignment = AlignmentView(preview_file)

    def scan(self):
        import cv2
        reader = FrontQrReader(self.qr_pattern)
        LOG.info("Front QR decoder: %s", "ZXing-C++ with OpenCV fallback" if reader.zxing else "OpenCV")
        hd = True
        cap = None
        try:
            while not self.stop.is_set():
                try:
                    shot = self.requests.get_nowait()
                except queue.Empty:
                    shot = None
                if shot is not None:
                    if not shot.set_running_or_notify_cancel():
                        continue
                    if cap is not None:
                        self.alignment.hide()
                        cap.release()
                        cap = None
                    try:
                        shot.set_result(self._take_shot())
                    except (HardwareError, cv2.error):
                        shot.set_exception(HardwareError("Cannot capture from the configured inner camera"))
                    continue
                try:
                    if cap is None:
                        cap = open_camera(self.front, hd=hd)
                        first_frame = True
                    ok, frame = cap.read()
                    if not ok:
                        if first_frame and hd:
                            LOG.warning("Front camera returned no HD frame; retrying at 640x480")
                            hd = False
                        raise HardwareError("No front frame")
                    if first_frame:
                        LOG.info("Front camera %d scanning at %dx%d", self.front, frame.shape[1], frame.shape[0])
                        first_frame = False
                    status, payload = reader.decode(frame)
                    reader.report(status)
                    self.alignment.update(frame, status)
                    if payload is not None:
                        with self.lock:
                            self.qr = time.monotonic(), payload
                    self.stop.wait(0.1)
                except (HardwareError, cv2.error):
                    LOG.warning("Front camera %d unavailable. Check the index and other camera apps.", self.front)
                    if cap is not None:
                        self.alignment.hide()
                        cap.release()
                        cap = None
                    self.stop.wait(1)
        finally:
            self.alignment.hide()
            if cap is not None:
                cap.release()

    def _take_shot(self):
        # One USB camera streams at a time. All frames come from after the user's request.
        return capture_inner(self.inner, self.stop)

    def current_qr(self):
        with self.lock:
            if self.qr and time.monotonic() - self.qr[0] < 4:
                return self.qr[1]
            return None

    def capture(self):
        shot = Future()
        try:
            self.requests.put_nowait(shot)
            return shot.result(timeout=12)
        except (queue.Full, FutureTimeout) as exc:
            shot.cancel()
            raise HardwareError("Timed out waiting for the inner camera") from exc


def preview(front, inner):
    import cv2
    which = 0
    cap = None
    try:
        while True:
            if cap is None:
                cap = open_camera((front, inner)[which], hd=which == 0)
            ok, frame = cap.read()
            if not ok:
                raise HardwareError("No webcam frame")
            cv2.putText(frame, ("FRONT - QR", "INNER - TRAY")[which], (12, 30),
                        cv2.FONT_HERSHEY_SIMPLEX, 0.8, (0, 255, 0), 2)
            cv2.imshow("EcoCycle cameras - Tab: switch, Q: quit", frame)
            key = cv2.waitKey(25) & 255
            if key in (27, ord("q")):
                break
            if key == 9:
                cap.release()
                cap = None
                which = 1 - which
    finally:
        if cap is not None:
            cap.release()
        cv2.destroyAllWindows()
