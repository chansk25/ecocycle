#include <SPI.h>
#include <MFRC522.h>
#include <ESP32Servo.h>
#include <esp_system.h>

const int TRIG = 13, ECHO = 14;  // HC-SR04 ECHO via 560 ohm / 1 kohm divider
const int SS_PIN = 21, RST_PIN = 22;
const int DOOR_SERVO_PIN = 26;  // black collection door
const int TRAY_SERVO_PIN = 25;  // blue disposal tray
// Retain the bench-tested input values. ESP32Servo clamps write(200) to its endpoint.
const int HOME_ANGLE = 200, OPEN_ANGLE = 0;
const unsigned long TRAY_HOLD_MS = 5000, CARD_WINDOW_MS = 30000;
MFRC522 rfid(SS_PIN, RST_PIN);
Servo doorServo, trayServo;
byte lastVersion = 0, matchingReads = 0;
const byte REQUIRED_READS = 3;
unsigned long lastReport = 0, lastTap = 0, lastTip = 0;
bool trayTipped = false;
char bootId[17], tapId[17] = "", lastDoorId[33] = "";
char lineBuffer[100];
size_t lineUsed = 0;
bool discardLine = false;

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

bool setTarget(Servo &servo, int pin, int angle) {
  if (!servo.attached()) {
    servo.setPeriodHertz(50);
    servo.attach(pin, 1000, 2000);
    if (!servo.attached()) return false;
  }
  servo.write(angle);
  return true;
}

void setTray(bool tip) {
  if (!setTarget(trayServo, TRAY_SERVO_PIN, tip ? OPEN_ANGLE : HOME_ANGLE)) return;
  trayTipped = tip;
  lastTip = millis();
  Serial.printf("Blue tray D25 servo command: %d\n", tip ? OPEN_ANGLE : HOME_ANGLE);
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
  tapId[0] = '\0';
  strcpy(lastDoorId, id);
  if (setTarget(doorServo, DOOR_SERVO_PIN, open ? OPEN_ANGLE : HOME_ANGLE)) {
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
      if (!discardLine && lineUsed) handleDoorLine(lineBuffer);
      lineUsed = 0;
      discardLine = false;
    } else if (!discardLine) {
      if (!lineUsed && (c == 't' || c == 'b')) setTray(c == 't');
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
  Serial.begin(115200);
  newId(bootId);
  // A restart while a collector is reaching inside must not move or confirm the door.
  pinMode(DOOR_SERVO_PIN, OUTPUT);
  digitalWrite(DOOR_SERVO_PIN, LOW);
  setTray(false);
  pinMode(TRIG, OUTPUT);
  digitalWrite(TRIG, LOW);
  pinMode(ECHO, INPUT);
  pinMode(SS_PIN, OUTPUT);
  digitalWrite(SS_PIN, HIGH);
  SPI.begin(18, 19, 23, SS_PIN);
}

void loop() {
  handleSerial();
  if (trayTipped && millis() - lastTip >= TRAY_HOLD_MS) setTray(false);
  if (millis() - lastReport >= 1000) {
    lastReport = millis();
    Serial.printf("D26 V2 %s\n", bootId);
    reportDistance();
    reportReader();
  }
  if (matchingReads == REQUIRED_READS && rfid.PICC_IsNewCardPresent() && rfid.PICC_ReadCardSerial()) {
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
  delay(5);
}
