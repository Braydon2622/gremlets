// Gremlets Keypad 2: the 9 version 2 Gremlets on a forest walk.
// Board: Adafruit ESP32-S3 Reverse TFT Feather. Knob: Adafruit I2C STEMMA QT Rotary Encoder.
//
//   Turn the knob clockwise ........ your Gremlet grows its bonsai (fully grown: blossoms, fruit and a bird)
//   Turn the knob counterclockwise . the seasons turn: spring, summer, autumn, winter
//   Press the knob ................. a berry pops off the bonsai and your Gremlet eats it
//   D0 (left) ...................... pet
//   D1 (middle) .................... dance
//   D2 (right) ..................... next Gremlet (each one grows its own bonsai)
//   Leave it alone ................. night falls, it sleeps, and the screen turns off after 4 minutes
//
// Libraries: Adafruit ST7735 and ST7789, Adafruit GFX, Adafruit seesaw, Adafruit MAX1704X.
// Board: Tools > Board > esp32 > Adafruit Feather ESP32-S3 Reverse TFT.

#include <Adafruit_GFX.h>
#include <Adafruit_ST7789.h>
#include <Adafruit_seesaw.h>
#include <Adafruit_MAX1704X.h>
#include <Preferences.h>
#include "game.h"

Adafruit_ST7789 tft(TFT_CS, TFT_DC, TFT_RST);
GFXcanvas16 canvas(240, 135);
Adafruit_seesaw knob;
Adafruit_MAX17048 battery;
Preferences prefs;

const int KNOB_BUTTON = 24;
bool haveKnob = false, haveBattery = false, screenOn = true;
int32_t lastKnobPos = 0;
bool knobWas = false;
uint32_t lastSave = 0, lastBattRead = 0;
int battPct = -1;

struct Btn { int pin; bool activeLow; bool was; uint32_t at; };
Btn btns[3] = {{0, true, false, 0}, {1, false, false, 0}, {2, false, false, 0}};

void screenWake() { if (!screenOn) { digitalWrite(TFT_BACKLITE, HIGH); screenOn = true; } }

void readInputs() {
  for (int i = 0; i < 3; i++) {
    bool down = digitalRead(btns[i].pin) == (btns[i].activeLow ? LOW : HIGH);
    if (down && !btns[i].was && millis() - btns[i].at > 120) {
      btns[i].at = millis(); screenWake();
      if (i == 0) G::pet(); else if (i == 1) G::dance(); else G::nextGremlet();
    }
    btns[i].was = down;
  }
  if (!haveKnob) return;
  int32_t pos = knob.getEncoderPosition();
  int d = lastKnobPos - pos;          // clockwise is positive
  if (d != 0) {
    lastKnobPos = pos; screenWake();
    if (d > 0) G::growTurn(d); else G::seasonTurn(-d);
  }
  bool kdown = !knob.digitalRead(KNOB_BUTTON);
  if (kdown && !knobWas) { screenWake(); G::feed(); }
  knobWas = kdown;
}

void save() {
  prefs.putInt("species", G::S.species);
  prefs.putFloat("season", G::S.season);
  prefs.putFloat("full", G::S.fullness);
  prefs.putFloat("camx", G::S.camX);
  prefs.putBytes("growth", G::S.growth, sizeof(G::S.growth));
}

void setup() {
  Serial.begin(115200);
  pinMode(TFT_I2C_POWER, OUTPUT); digitalWrite(TFT_I2C_POWER, HIGH);
  pinMode(TFT_BACKLITE, OUTPUT); digitalWrite(TFT_BACKLITE, HIGH);
  delay(20);
  tft.init(135, 240);
  tft.setRotation(3);
  tft.setSPISpeed(40000000);
  tft.fillScreen(0);

  pinMode(0, INPUT_PULLUP);
  pinMode(1, INPUT_PULLDOWN);
  pinMode(2, INPUT_PULLDOWN);

  haveKnob = knob.begin(0x37);
  haveBattery = battery.begin();
  if (!haveKnob && !haveBattery) haveKnob = knob.begin(0x36);
  if (haveKnob) { knob.pinMode(KNOB_BUTTON, INPUT_PULLUP); lastKnobPos = knob.getEncoderPosition(); }

  prefs.begin("gremlets2", false);
  G::S.species = constrain(prefs.getInt("species", 6), 0, SPECIES_COUNT - 1);
  G::S.season = prefs.getFloat("season", 0.0f);
  G::S.fullness = prefs.getFloat("full", 0.7f);
  G::S.camX = prefs.getFloat("camx", 0.0f);
  prefs.getBytes("growth", G::S.growth, sizeof(G::S.growth));
  for (auto& b : G::S.bits) b.life = 0;

  G::now = millis();
  G::S.lastInput = G::now;
  G::play(A_WAVE, false);
  G::showLabel(SPECIES[G::S.species].name, 1500);
  if (!haveKnob) Serial.println("No knob found: check the cable and the A0 jumper");
}

void loop() {
  static uint32_t last = millis();
  uint32_t t = millis();
  float dt = (t - last) / 1000.0f; if (dt > 0.1f) dt = 0.1f;
  last = t; G::now = t;

  readInputs();
  G::update(dt);

  if (haveBattery && t - lastBattRead > 5000) { lastBattRead = t; battPct = constrain((int)battery.cellPercent(), 0, 100); }

  if (G::S.mode == G::SLEEP && screenOn && t - G::S.lastInput > 240000) { digitalWrite(TFT_BACKLITE, LOW); screenOn = false; }
  if (screenOn) {
    G::draw(canvas, haveBattery ? battPct : -1);
    tft.drawRGBBitmap(0, 0, canvas.getBuffer(), 240, 135);
  }
  if (t - lastSave > 30000) { lastSave = t; save(); }
  delay(screenOn ? 1 : 50);
}
