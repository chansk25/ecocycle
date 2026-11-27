#include <SPI.h>
#include <MFRC522.h>
#include <ESP32Servo.h>
#include <esp_system.h>
#include <nvs.h>

const int TRIG = 13, ECHO = 14;  // HC-SR04 ECHO via 560 ohm / 1 kohm divider
const int SS_PIN = 21, RST_PIN = 22;
const int DOOR_SERVO_PIN = 26;  // black collection door
const int TRAY_SERVO_PIN = 25;  // blue disposal tray
const int INTAKE_SERVO_PIN = 33;  // green user deposit door
const int TRAY_LED_PIN = 27;  // two LEDs, each with its own series resistor to GND
const int BUZZER_PIN = 32;
const int BUZZER_ON_LEVEL = HIGH;  // Set to LOW for an active-low 3.3 V buzzer module.
const int BUZZER_OFF_LEVEL = BUZZER_ON_LEVEL == HIGH ? LOW : HIGH;
const unsigned long BEEP_MS = 120, BEEP_GAP_MS = 100, PATTERN_GAP_MS = 300;
// Retain the bench-tested input values. ESP32Servo clamps write(200) to its endpoint.
const int HOME_ANGLE = 200, OPEN_ANGLE = 0;
const int INTAKE_CLOSED_ANGLE = 200, INTAKE_OPEN_ANGLE = 0;
// Estimated travel time, not a physical closed-door sensor.
const unsigned long INTAKE_SETTLE_MS = 900, TRAY_HOME_SETTLE_MS = 900;
const unsigned long TRAY_HOLD_MS = 5000, CARD_WINDOW_MS = 30000;
const unsigned long LIGHT_LEASE_MS = 45000;  // Switch off if the USB station disappears.
const unsigned long BOOT_HOME_WINDOW_MS = 30000;
MFRC522 rfid(SS_PIN, RST_PIN);
Servo doorServo, trayServo, intakeServo;
byte lastVersion = 0, matchingReads = 0;
const byte REQUIRED_READS = 3;
unsigned long lastReport = 0, lastTap = 0, lastTip = 0;
bool trayTipped = false;
bool trayHomeCommanded = false, intakeMoving = false, intakeOpen = false;
unsigned long intakeStarted = 0;
char intakeId[33] = "", usedTipProof[33] = "";
bool lightOn = false;
unsigned long lastLightOn = 0;
char bootId[17], tapId[17] = "", lastDoorId[33] = "";
char lineBuffer[100];
size_t lineUsed = 0;
bool discardLine = false;
nvs_handle_t doorNvs;
bool doorNvsReady = false, bootHomePending = false;
unsigned long bootStarted = 0;
char lastQrBeepId[33] = "";
bool buzzerOn = false;
byte additionalBeeps = 0, queuedBeeps = 0;
unsigned long buzzerChanged = 0;

// A..P encodes one nibble. Black-door commands contain no legacy single-byte controls.
void newId(char *out) {
  uint8_t bytes[8];
  esp_fill_random(bytes, sizeof(bytes));
  for (size_t i = 0; i < sizeof(bytes); ++i) {
    out[i * 2] = 'A' + (bytes[i] >> 4);
    out[i * 2 + 1] = 'A' + (bytes[i] & 15);
  }
  out[16] = '\0';
}

bool validId(const char *value, size_t length) {
  if (!value || strlen(value) != length) return false;
  for (size_t i = 0; i < length; ++i) {
    if (value[i] < 'A' || value[i] > 'P') return false;
  }
  return true;
}

// One short beep for a verified QR, two for an authorized collector opening.
// Advance in loop() so the buzzer uses neither a servo PWM timer nor delay().
void tickBuzzer() {
  const unsigned long now = millis();
  const unsigned long elapsed = now - buzzerChanged;
  if (buzzerOn) {
    if (elapsed < BEEP_MS) return;
    digitalWrite(BUZZER_PIN, BUZZER_OFF_LEVEL);
    buzzerOn = false;
    buzzerChanged = now;
    return;
  }
  if (additionalBeeps) {
    if (elapsed < BEEP_GAP_MS) return;
    --additionalBeeps;
  } else {
    if (!queuedBeeps || elapsed < PATTERN_GAP_MS) return;
    additionalBeeps = queuedBeeps - 1;
    queuedBeeps = 0;
  }
  digitalWrite(BUZZER_PIN, BUZZER_ON_LEVEL);
  buzzerOn = true;
  buzzerChanged = now;
}

void handleQrBeep(char *line) {
  char *rest;
  strtok_r(line, " ", &rest);
  const char *boot = strtok_r(nullptr, " ", &rest);
  const char *id = strtok_r(nullptr, " ", &rest);
  const char *event = strtok_r(nullptr, " ", &rest);
  if (!boot || strcmp(boot, bootId) || !validId(id, 32) || !event ||
      strcmp(event, "QR") || strtok_r(nullptr, " ", &rest)) return;
  if (strcmp(lastQrBeepId, id)) {
    strcpy(lastQrBeepId, id);
    queuedBeeps = 1;
    tickBuzzer();
  }
  Serial.printf("D32 ACK %s %s QR\n", bootId, id);
}

bool setTarget(Servo &servo, int pin, int angle) {
  if (!servo.attached()) {
    servo.setPeriodHertz(50);
    servo.attach(pin, 1000, 2000);
    if (!servo.attached()) return false;
  }
  servo.write(angle);
  return true;
}

void readDoorGuard() {
  doorNvsReady = nvs_open("ecocycle_d26", NVS_READWRITE, &doorNvs) == ESP_OK;
  uint8_t collectorOpen = 1;
  if (doorNvsReady) {
    const esp_err_t result = nvs_get_u8(doorNvs, "collector_open", &collectorOpen);
    // A first installation has no local history. The station must still verify the bin.
    bootHomePending = result == ESP_ERR_NVS_NOT_FOUND || (result == ESP_OK && collectorOpen == 0);
  }
}

bool saveDoorGuard(bool collectorOpen) {
  return doorNvsReady && nvs_set_u8(doorNvs, "collector_open", collectorOpen ? 1 : 0) == ESP_OK &&
         nvs_commit(doorNvs) == ESP_OK;
}

void handleBootHome(const char *line) {
  const bool home = strncmp(line, "HOME ", 5) == 0;
  if (strcmp(line + 5, bootId) != 0) return;
  if (!home) {
    bootHomePending = false;
    Serial.printf("D26 ACK %s SKIP\n", bootId);
    return;
  }
  if (!bootHomePending || millis() - bootStarted >= BOOT_HOME_WINDOW_MS) return;
  bootHomePending = false;
  if (setTarget(doorServo, DOOR_SERVO_PIN, HOME_ANGLE)) Serial.printf("D26 ACK %s HOME\n", bootId);
}

void setTray(bool tip) {
  if (!setTarget(trayServo, TRAY_SERVO_PIN, tip ? OPEN_ANGLE : HOME_ANGLE)) return;
  trayTipped = tip;
  trayHomeCommanded = !tip;
  lastTip = millis();
  Serial.printf("Blue tray D25 servo command: %d\n", tip ? OPEN_ANGLE : HOME_ANGLE);
}

// A command can identify only this boot. Opening also invalidates the sealed
// capture id at once, so an old tray request cannot follow an adjustment.
void handleIntakeLine(char *line) {
  char *rest;
  strtok_r(line, " ", &rest);
  const char *boot = strtok_r(nullptr, " ", &rest);
  const char *id = strtok_r(nullptr, " ", &rest);
  const char *action = strtok_r(nullptr, " ", &rest);
  if (!boot || strcmp(boot, bootId) || !validId(id, 32) || !action ||
      strtok_r(nullptr, " ", &rest) || !trayHomeCommanded ||
      millis() - lastTip < TRAY_HOME_SETTLE_MS) return;
  const bool open = !strcmp(action, "OPEN");
  if (!open && strcmp(action, "CLOSE")) return;
  if (!strcmp(id, intakeId)) {
    if (!intakeMoving && open == intakeOpen) Serial.printf("D33 ACK %s %s %s\n", bootId, id, action);
    return;
  }
  if (intakeMoving) return;
  if (!setTarget(intakeServo, INTAKE_SERVO_PIN, open ? INTAKE_OPEN_ANGLE : INTAKE_CLOSED_ANGLE)) return;
  strcpy(intakeId, id);
  intakeOpen = open;
  intakeMoving = true;
  intakeStarted = millis();
}

void handleTipLine(char *line) {
  char *rest;
  strtok_r(line, " ", &rest);
  const char *boot = strtok_r(nullptr, " ", &rest);
  const char *proof = strtok_r(nullptr, " ", &rest);
  if (!boot || strcmp(boot, bootId) || !validId(proof, 32) || strtok_r(nullptr, " ", &rest) ||
      !trayHomeCommanded || millis() - lastTip < TRAY_HOME_SETTLE_MS || intakeMoving ||
      intakeOpen || strcmp(intakeId, proof) || !strcmp(usedTipProof, proof)) return;
  setTray(true);
  if (trayTipped) {
    strcpy(usedTipProof, proof);
    Serial.printf("D25 ACK %s %s TIP\n", bootId, proof);
  }
}

void handleDoorLine(char *line) {
  char *rest;
  const char *prefix = strtok_r(line, " ", &rest);
  const char *boot = strtok_r(nullptr, " ", &rest);
  const char *id = strtok_r(nullptr, " ", &rest);
  const char *action = strtok_r(nullptr, " ", &rest);
  const char *tap = strtok_r(nullptr, " ", &rest);
  if (!prefix || strcmp(prefix, "DOOR") || !boot || strcmp(boot, bootId) ||
      !validId(id, 32) || !strcmp(id, lastDoorId) || !action || strtok_r(nullptr, " ", &rest)) return;
  const bool open = !strcmp(action, "OPEN");
  if (open) {
    if (!tap || !tapId[0] || strcmp(tap, tapId) || millis() - lastTap >= CARD_WINDOW_MS) return;
  } else if (strcmp(action, "CLOSE") || tap) return;
  bootHomePending = false;
  tapId[0] = '\0';
  strcpy(lastDoorId, id);
  // Power can fail between the movement and the cloud ACK. Arm the persistent
  // guard first so the next boot cannot close on an unfinished collection.
  if (open && !saveDoorGuard(true)) {
    Serial.println("D26: could not persist collection guard");
    return;
  }
  if (setTarget(doorServo, DOOR_SERVO_PIN, open ? OPEN_ANGLE : HOME_ANGLE)) {
    if (open) {
      queuedBeeps = 2;
      tickBuzzer();
    }
    if (!open && !saveDoorGuard(false)) Serial.println("D26: collection guard could not be cleared");
    // Confirms the PWM target only. No physical limit switch is installed.
    Serial.printf("D26 ACK %s %s %s\n", bootId, id, action);
  }
}

void handleSerial() {
  while (Serial.available()) {
    const char c = Serial.read();
    if (c == '\r') continue;
    if (c == '\n') {
      lineBuffer[lineUsed] = '\0';
      if (!discardLine && lineUsed) {
        if (!strcmp(lineBuffer, "LIGHT ON") || !strcmp(lineBuffer, "LIGHT OFF")) {
          lightOn = !strcmp(lineBuffer, "LIGHT ON");
          digitalWrite(TRAY_LED_PIN, lightOn ? HIGH : LOW);
          lastLightOn = millis();
          Serial.println(lightOn ? "D27 ACK ON" : "D27 ACK OFF");
        } else if (!strncmp(lineBuffer, "BEEP ", 5)) {
          handleQrBeep(lineBuffer);
        } else if (!strncmp(lineBuffer, "INTAKE ", 7)) {
          handleIntakeLine(lineBuffer);
        } else if (!strncmp(lineBuffer, "TIP ", 4)) {
          handleTipLine(lineBuffer);
        } else if (!strncmp(lineBuffer, "HOME ", 5) || !strncmp(lineBuffer, "SKIP ", 5)) {
          handleBootHome(lineBuffer);
        } else {
          handleDoorLine(lineBuffer);
        }
      }
      lineUsed = 0;
      discardLine = false;
    } else if (!discardLine) {
      if (!lineUsed && c == 'b') setTray(false);
      else if (!lineUsed && c == 't') continue;  // Legacy unguarded tip is disabled.
      else if (lineUsed < sizeof(lineBuffer) - 1) lineBuffer[lineUsed++] = c;
      else discardLine = true;
    }
  }
}

void reportDistance() {
  digitalWrite(TRIG, LOW);
  delayMicroseconds(2);
  digitalWrite(TRIG, HIGH);
  delayMicroseconds(10);
  digitalWrite(TRIG, LOW);
  unsigned long us = pulseIn(ECHO, HIGH, 30000);
  if (us) Serial.printf("Distance: %.1f cm\n", us * 0.0343f / 2);
  else Serial.println("Distance: No echo");
}

void reportReader() {
  if (!matchingReads) { rfid.PCD_Init(); delay(5); }
  const byte version = rfid.PCD_ReadRegister(MFRC522::VersionReg);
  if (version == 0 || version == 0xFF) {
    matchingReads = 0;
    Serial.printf("RFID: 0x%02X | No SPI response\n", version);
    return;
  }
  if (version != lastVersion) matchingReads = 0;
  lastVersion = version;
  if (matchingReads < REQUIRED_READS) ++matchingReads;
  Serial.printf("RFID: 0x%02X | %s\n", version, matchingReads < REQUIRED_READS ? "Checking stability" : "Tap card");
}

void setup() {
  pinMode(BUZZER_PIN, OUTPUT);
  digitalWrite(BUZZER_PIN, BUZZER_OFF_LEVEL);
  pinMode(TRAY_LED_PIN, OUTPUT);
  digitalWrite(TRAY_LED_PIN, LOW);
  Serial.begin(115200);
  newId(bootId);
  bootStarted = millis();
  pinMode(DOOR_SERVO_PIN, OUTPUT);
  digitalWrite(DOOR_SERVO_PIN, LOW);
  pinMode(INTAKE_SERVO_PIN, OUTPUT);
  digitalWrite(INTAKE_SERVO_PIN, LOW);  // Green door stays unpowered until a session requests a target.
  readDoorGuard();
  setTray(false);
  pinMode(TRIG, OUTPUT);
  digitalWrite(TRIG, LOW);
  pinMode(ECHO, INPUT);
  pinMode(SS_PIN, OUTPUT);
  digitalWrite(SS_PIN, HIGH);
  SPI.begin(18, 19, 23, SS_PIN);
}

void loop() {
  tickBuzzer();
  if (intakeMoving && millis() - intakeStarted >= INTAKE_SETTLE_MS) {
    intakeMoving = false;
    Serial.printf("D33 ACK %s %s %s\n", bootId, intakeId, intakeOpen ? "OPEN" : "CLOSE");
  }
  if (bootHomePending && millis() - bootStarted >= BOOT_HOME_WINDOW_MS) bootHomePending = false;
  if (lightOn && millis() - lastLightOn >= LIGHT_LEASE_MS) {
    digitalWrite(TRAY_LED_PIN, LOW);
    lightOn = false;
  }
  if (trayTipped && millis() - lastTip >= TRAY_HOLD_MS) setTray(false);
  if (millis() - lastReport >= 1000) {
    lastReport = millis();
    Serial.printf("D26 V2 %s\n", bootId);
    if (!intakeId[0]) Serial.printf("D33 V1 %s UNKNOWN\n", bootId);
    else Serial.printf("D33 V1 %s %s %s\n", bootId,
                       intakeMoving ? "MOVING" : intakeOpen ? "OPEN" : "CLOSED", intakeId);
    if (bootHomePending) Serial.printf("D26 HOME %s\n", bootId);
    Serial.println("D27 LIGHT V1");
    Serial.println("D32 BUZZER V1");
    reportDistance();
    reportReader();
  }
  if (matchingReads == REQUIRED_READS && rfid.PICC_IsNewCardPresent() && rfid.PICC_ReadCardSerial()) {
    bootHomePending = false;
    const byte size = rfid.uid.size;
    tapId[0] = '\0';
    if (size == 4 || size == 7 || size == 10) {
      newId(tapId);
      lastTap = millis();
      Serial.printf("D26 UID %s %s ", bootId, tapId);
      for (byte i = 0; i < size; ++i) Serial.printf("%02X", rfid.uid.uidByte[i]);
      Serial.println();
    }
    rfid.PICC_HaltA();
  }
  handleSerial();
  delay(5);
}
