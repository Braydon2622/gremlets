// Gremlets Keypad: your Gremlet living on a tiny screen you can carry.
// Board: Adafruit ESP32-S3 Reverse TFT Feather (240x135 screen, 3 buttons on the front)
// Knob: Adafruit I2C STEMMA QT Rotary Encoder, plugged into the STEMMA QT port
//
// Controls
//   Turn the knob ........ your Gremlet walks left or right (spin it fast and it gets dizzy)
//   Press the knob ....... drop a berry to feed it
//   Left button (D0) ..... pet it
//   Middle button (D1) ... play: it dances
//   Right button (D2) .... switch to the next Gremlet
//   Leave it alone ....... it yawns, falls asleep, and the screen turns off to save battery
//
// Arduino libraries (Tools > Manage Libraries): Adafruit ST7735 and ST7789, Adafruit GFX, Adafruit seesaw,
// Adafruit MAX1704X. Board: "Adafruit Feather ESP32-S3 Reverse TFT" (install "esp32 by Espressif Systems").

#include <Adafruit_GFX.h>
#include <Adafruit_ST7789.h>
#include <Adafruit_seesaw.h>
#include <Adafruit_MAX1704X.h>
#include <Preferences.h>
#include "sprites.h"

// ---------------------------------------------------------------- hardware
Adafruit_ST7789 tft(TFT_CS, TFT_DC, TFT_RST);
GFXcanvas16 canvas(240, 135);
Adafruit_seesaw knob;
Adafruit_MAX17048 battery;
Preferences prefs;

const int KNOB_BUTTON = 24;      // the push switch inside the knob (seesaw pin)
bool haveKnob = false, haveBattery = false;
int32_t lastKnobPos = 0;

const int W = 240, H = 135, GROUND = 124, SCALE = 3;
const uint16_t SKY_TOP = 0x1A6B, SKY_BOT = 0x3D10, GRASS = 0x2C64, GRASS_DARK = 0x1B03, DIRT = 0x6A84;

// ---------------------------------------------------------------- state
int speciesIdx = 0;
float x = 120, goX = 120;
int facing = 1;
Anim anim = A_IDLE;
int frame = 0;
uint32_t frameStart = 0;
bool loopAnim = true;
uint32_t animUntil = 0;

enum Mode { FREE, EAT, PET, PLAY, DIZZY, SLEEPY, SLEEP, WAKE };
Mode mode = FREE;
uint32_t modeUntil = 0;

float fullness = 0.7f;           // 0 = starving, 1 = full
uint32_t lastInput = 0, lastSave = 0, lastWander = 0, lastFullTick = 0;
bool screenOn = true;

struct Berry { bool on; float x, y, vy; } berry = {false, 0, 0, 0};
struct Bit { float x, y, vy, life; uint8_t kind; };   // kind 0 heart, 1 spark, 2 zzz
Bit bits[24];
float knobVel = 0;
uint32_t lastKnobAt = 0;
float spinHot = 0;

// ---------------------------------------------------------------- helpers
const Species& sp() { return SPECIES[speciesIdx]; }

void play(Anim a, bool loop = true, uint32_t ms = 0) {
  if (anim != a) { anim = a; frame = 0; frameStart = millis(); }
  loopAnim = loop;
  animUntil = ms ? millis() + ms : 0;
}

void setMode(Mode m, uint32_t ms = 0) { mode = m; modeUntil = ms ? millis() + ms : 0; }

void addBits(uint8_t kind, int n, float cx, float cy) {
  for (int i = 0; i < 24 && n > 0; i++) {
    if (bits[i].life > 0) continue;
    bits[i] = {cx + random(-14, 15), cy + random(-6, 6), -(float)random(10, 30), 1.2f + random(0, 50) / 100.0f, kind};
    n--;
  }
}

void wakeUp() {
  lastInput = millis();
  if (!screenOn) { digitalWrite(TFT_BACKLITE, HIGH); screenOn = true; }
  if (mode == SLEEP || mode == SLEEPY) { setMode(WAKE, 900); play(A_WAKE, false); }
}

// ---------------------------------------------------------------- input
void onTurn(int detents) {
  wakeUp();
  uint32_t t = millis();
  float dt = max(0.016f, (t - lastKnobAt) / 1000.0f);
  knobVel = knobVel * 0.6f + (detents / dt) * 0.4f;
  lastKnobAt = t;
  if (mode == FREE || mode == WAKE) goX = constrain(x + detents * 14, 20, W - 20);
}

void onKnobPress() {           // feed
  wakeUp();
  if (berry.on || mode == SLEEP) return;
  berry = {true, constrain(goX + facing * 10, 16.0f, W - 16.0f), 18, 0};
}

void onPet() {
  wakeUp();
  if (mode == SLEEP || mode == WAKE) return;
  setMode(PET, 1600); play(A_PET, true);
  addBits(0, 4, x, GROUND - 70);
}

void onPlay() {
  wakeUp();
  if (mode == SLEEP || mode == WAKE) return;
  setMode(PLAY, 2400); play(A_DANCE, true);
  addBits(1, 6, x, GROUND - 60);
  fullness = max(0.0f, fullness - 0.02f);
}

void onSwitch() {
  wakeUp();
  addBits(1, 10, x, GROUND - 40);
  speciesIdx = (speciesIdx + 1) % SPECIES_COUNT;
  setMode(FREE); play(A_WAVE, false, 1200);
  prefs.putInt("species", speciesIdx);
}

struct Btn { int pin; bool activeLow; bool was; uint32_t at; };
Btn btns[3] = {{0, true, false, 0}, {1, false, false, 0}, {2, false, false, 0}};
bool knobWas = false;

void readInputs() {
  for (int i = 0; i < 3; i++) {
    bool down = digitalRead(btns[i].pin) == (btns[i].activeLow ? LOW : HIGH);
    if (down && !btns[i].was && millis() - btns[i].at > 120) {
      btns[i].at = millis();
      if (i == 0) onPet(); else if (i == 1) onPlay(); else onSwitch();
    }
    btns[i].was = down;
  }
  if (!haveKnob) return;
  int32_t pos = knob.getEncoderPosition();
  if (pos != lastKnobPos) { onTurn(lastKnobPos - pos); lastKnobPos = pos; }
  bool kdown = !knob.digitalRead(KNOB_BUTTON);
  if (kdown && !knobWas) onKnobPress();
  knobWas = kdown;
}

// ---------------------------------------------------------------- behavior
void update(float dt) {
  uint32_t t = millis();

  // spin the knob fast and it gets dizzy
  knobVel *= powf(0.02f, dt);
  if (fabsf(knobVel) > 18 && mode == FREE) {
    spinHot += dt;
    if (spinHot > 0.35f) { setMode(DIZZY, 2200); play(A_DIZZY, true); spinHot = 0; }
  } else spinHot = 0;

  if (modeUntil && t > modeUntil) {
    if (mode == SLEEPY) { setMode(SLEEP); play(A_SLEEP, true); }
    else { setMode(FREE); play(A_IDLE); }
  }

  // berry falls, then the Gremlet goes and eats it
  if (berry.on) {
    if (berry.y < GROUND - 4) { berry.vy += 300 * dt; berry.y = min(berry.y + berry.vy * dt, (float)GROUND - 4); }
    if (mode == FREE) goX = berry.x;
    if (fabsf(x - berry.x) < 8 && berry.y >= GROUND - 4 && mode == FREE) {
      berry.on = false;
      setMode(EAT, 1500); play(A_REACT, true);
      fullness = min(1.0f, fullness + 0.25f);
      addBits(0, 3, x, GROUND - 70);
    }
  }

  // walking
  if (mode == FREE || mode == WAKE) {
    float d = goX - x;
    if (fabsf(d) > 2) {
      facing = d > 0 ? 1 : -1;
      x += facing * min(fabsf(d), 45.0f * dt);
      if (anim != A_WALK && mode == FREE) play(A_WALK);
    } else if (mode == FREE && (anim == A_WALK || (animUntil && t > animUntil))) {
      play(random(4) == 0 ? A_LOOK : A_IDLE);
    }
    // wander by itself now and then
    if (mode == FREE && !berry.on && t - lastWander > 5000 + random(6000) && t - lastInput > 3000) {
      lastWander = t; goX = random(30, W - 30);
    }
  }

  // getting sleepy
  if (mode == FREE && !berry.on && t - lastInput > 45000) { setMode(SLEEPY, 2400); play(A_YAWN, false); }
  if (mode == SLEEP && random(1000) < 12) addBits(2, 1, x + facing * 18, GROUND - 80);
  if (mode == SLEEP && screenOn && t - lastInput > 180000) { digitalWrite(TFT_BACKLITE, LOW); screenOn = false; }

  // hunger: full to empty in about 8 hours
  if (t - lastFullTick > 1000) { lastFullTick = t; fullness = max(0.0f, fullness - 1.0f / (8 * 3600)); }

  // little hearts, sparks and zzz float up
  for (auto& b : bits) if (b.life > 0) { b.life -= dt; b.y += b.vy * dt; }

  // animation frames
  const Species& s = sp();
  int from = s.tags[anim][0], to = s.tags[anim][1];
  uint16_t dur = pgm_read_word(&s.dur[from + frame]);
  if (t - frameStart >= dur) {
    frameStart = t;
    if (from + frame < to) frame++;
    else if (loopAnim) frame = 0;
  }

  if (t - lastSave > 60000) { lastSave = t; prefs.putFloat("full", fullness); }
}

// ---------------------------------------------------------------- drawing
void drawHeart(int cx, int cy, uint16_t c) {
  canvas.fillCircle(cx - 2, cy, 2, c); canvas.fillCircle(cx + 2, cy, 2, c);
  canvas.fillTriangle(cx - 4, cy + 1, cx + 4, cy + 1, cx, cy + 6, c);
}

void drawSprite(int cx, int bottom) {
  const Species& s = sp();
  int idx = s.tags[anim][0] + frame;
  const uint16_t* f = s.px + idx * FRAME_W * FRAME_H;
  int left = cx - FRAME_W * SCALE / 2, top = bottom - FRAME_H * SCALE;
  for (int yy = 0; yy < FRAME_H; yy++)
    for (int xx = 0; xx < FRAME_W; xx++) {
      uint16_t c = pgm_read_word(&f[yy * FRAME_W + (facing < 0 ? FRAME_W - 1 - xx : xx)]);
      if (c != TRANSPARENT) canvas.fillRect(left + xx * SCALE, top + yy * SCALE, SCALE, SCALE, c);
    }
}

void draw() {
  // sky and ground
  for (int y = 0; y < GROUND; y += 4) {
    uint8_t k = y * 255 / GROUND;
    uint16_t r = ((SKY_TOP >> 11) * (255 - k) + (SKY_BOT >> 11) * k) / 255;
    uint16_t g = (((SKY_TOP >> 5) & 63) * (255 - k) + ((SKY_BOT >> 5) & 63) * k) / 255;
    uint16_t b = ((SKY_TOP & 31) * (255 - k) + (SKY_BOT & 31) * k) / 255;
    canvas.fillRect(0, y, W, 4, (r << 11) | (g << 5) | b);
  }
  canvas.fillRect(0, GROUND, W, H - GROUND, DIRT);
  canvas.fillRect(0, GROUND, W, 4, GRASS);
  for (int i = 0; i < W; i += 7) canvas.drawFastVLine(i, GROUND - 2 - (i * 7 % 3), 3, GRASS_DARK);
  if (mode == SLEEP) canvas.fillRect(0, 0, W, GROUND, 0x0846);   // lights out

  if (berry.on) { canvas.fillCircle(berry.x, berry.y, 4, 0xD8A7); canvas.drawFastVLine(berry.x, berry.y - 7, 3, GRASS); }

  drawSprite((int)x, GROUND + 2);

  for (auto& b : bits) if (b.life > 0) {
    if (b.kind == 0) drawHeart(b.x, b.y, 0xF96D);
    else if (b.kind == 1) canvas.fillRect(b.x, b.y, 3, 3, 0xFFE0);
    else { canvas.setTextColor(0xBDF7); canvas.setTextSize(1); canvas.setCursor(b.x, b.y); canvas.print("z"); }
  }

  // top bar: name, hunger, battery
  canvas.setTextSize(1); canvas.setTextColor(0xFFFF);
  canvas.setCursor(4, 4); canvas.print(sp().name);
  canvas.drawRect(90, 4, 52, 8, 0xFFFF);
  uint16_t fc = fullness > 0.5f ? 0x07E0 : fullness > 0.2f ? 0xFFE0 : 0xF800;
  canvas.fillRect(92, 6, (int)(48 * fullness), 4, fc);
  if (haveBattery) {
    int pct = constrain((int)battery.cellPercent(), 0, 100);
    canvas.setCursor(206, 4); canvas.print(pct); canvas.print("%");
  }
  if (fullness < 0.2f && mode == FREE && (millis() / 600) % 2) { canvas.setCursor(150, 4); canvas.setTextColor(0xF800); canvas.print("hungry"); }

  tft.drawRGBBitmap(0, 0, canvas.getBuffer(), W, H);
}

// ---------------------------------------------------------------- setup and loop
void setup() {
  Serial.begin(115200);
  pinMode(TFT_I2C_POWER, OUTPUT); digitalWrite(TFT_I2C_POWER, HIGH);   // powers the screen and the STEMMA QT port
  pinMode(TFT_BACKLITE, OUTPUT); digitalWrite(TFT_BACKLITE, HIGH);
  delay(20);
  tft.init(135, 240);
  tft.setRotation(3);
  tft.fillScreen(0);

  pinMode(0, INPUT_PULLUP);       // D0: pressed = LOW
  pinMode(1, INPUT_PULLDOWN);     // D1: pressed = HIGH
  pinMode(2, INPUT_PULLDOWN);     // D2: pressed = HIGH

  // The knob must be at address 0x37 (A0 jumper bridged), because the battery chip already uses 0x36.
  haveKnob = knob.begin(0x37);
  haveBattery = battery.begin();
  // Some boards use a different battery chip; then 0x36 is free and the knob can stay at its default.
  if (!haveKnob && !haveBattery) haveKnob = knob.begin(0x36);
  if (haveKnob) {
    knob.pinMode(KNOB_BUTTON, INPUT_PULLUP);
    lastKnobPos = knob.getEncoderPosition();
  }

  prefs.begin("gremlets", false);
  speciesIdx = constrain(prefs.getInt("species", 0), 0, SPECIES_COUNT - 1);
  fullness = prefs.getFloat("full", 0.7f);

  tft.setTextColor(0xFFFF); tft.setTextSize(2); tft.setCursor(40, 50); tft.print("Gremlets");
  tft.setTextSize(1); tft.setCursor(40, 80);
  tft.print(haveKnob ? "knob found" : "no knob: check A0 jumper + cable");
  delay(1200);
  lastInput = millis();
  play(A_WAVE, false, 1500);
}

void loop() {
  static uint32_t last = millis();
  uint32_t t = millis();
  float dt = (t - last) / 1000.0f; last = t;
  readInputs();
  update(dt);
  if (screenOn) draw();
  delay(screenOn ? 16 : 60);
}
