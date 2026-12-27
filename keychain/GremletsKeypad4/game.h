// Gremlets Keypad 3: the world, the Gremlet, its trail of bonsai, critters, finds, weather and seasons.
// Everything drawn or decided lives here. GremletsKeypad3.ino reads the buttons, knob, Wi-Fi time and weather.
#pragma once
#include <Adafruit_GFX.h>
#include <math.h>
#include "sprites.h"

namespace G {

const int W = 240, H = 135;
const int GROUND = 117;          // where feet touch
const int SCALE = 2;             // Gremlet drawn 2x (64 px tall)
const int GX = 120;              // Gremlet's spot on screen (it walks right, the world scrolls)
const float BIOME_LEN = 1100;
const float LOOP = BIOME_LEN * 5; // the forest loops, so you pass your trees again

// ================================================================ colors and noise
struct C3 { float r, g, b; };
inline C3 rgb(int r, int g, int b) { return {(float)r, (float)g, (float)b}; }
inline C3 mix(C3 a, C3 b, float t) { return {a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t}; }
inline C3 shade(C3 a, float k) { return {a.r * k, a.g * k, a.b * k}; }
inline uint16_t c565(C3 c) {
  int r = c.r < 0 ? 0 : c.r > 255 ? 255 : (int)c.r, g = c.g < 0 ? 0 : c.g > 255 ? 255 : (int)c.g, b = c.b < 0 ? 0 : c.b > 255 ? 255 : (int)c.b;
  return ((r & 0xF8) << 8) | ((g & 0xFC) << 3) | (b >> 3);
}
inline C3 from565(uint16_t c) { return rgb(((c >> 11) & 31) << 3, ((c >> 5) & 63) << 2, (c & 31) << 3); }
inline float clamp01(float v) { return v < 0 ? 0 : v > 1 ? 1 : v; }
inline float smooth(float t) { t = clamp01(t); return t * t * (3 - 2 * t); }
inline uint32_t hash32(int32_t i, uint32_t seed) {
  uint32_t h = (uint32_t)i * 374761393u + seed * 668265263u;
  h = (h ^ (h >> 13)) * 1274126177u;
  return h ^ (h >> 16);
}
inline float hashf(int32_t i, uint32_t seed) { return (hash32(i, seed) & 0xFFFF) / 65535.0f; }
inline float vnoise(float x, uint32_t seed) {
  int32_t i = (int32_t)floorf(x); float f = x - i;
  float a = hashf(i, seed), b = hashf(i + 1, seed);
  f = f * f * (3 - 2 * f);
  return a + (b - a) * f;
}
inline float wrapLoop(float x) { x = fmodf(x, LOOP); return x < 0 ? x + LOOP : x; }

// ================================================================ biomes
enum Biome { MEADOW, PINES, RUINS, LAKE, CHERRY, BIOME_COUNT };
const char* const BIOME_NAMES[] = {"the Meadow", "the Misty Pines", "the Old Ruins", "the Lakeside", "the Cherry Grove"};
struct Pal { C3 skyTop, skyBot, far, mid, grass, soil; };
const Pal PALS[BIOME_COUNT] = {
  {rgb(92, 170, 236), rgb(206, 236, 246), rgb(140, 176, 206), rgb(104, 176, 92), rgb(96, 184, 72), rgb(150, 112, 74)},
  {rgb(78, 128, 162), rgb(196, 222, 222), rgb(104, 138, 150), rgb(44, 104, 84), rgb(70, 140, 70), rgb(112, 92, 70)},
  {rgb(132, 122, 196), rgb(248, 204, 176), rgb(150, 126, 166), rgb(108, 124, 92), rgb(98, 150, 74), rgb(140, 120, 100)},
  {rgb(70, 168, 226), rgb(222, 244, 246), rgb(118, 168, 196), rgb(86, 156, 112), rgb(92, 170, 84), rgb(168, 140, 96)},
  {rgb(140, 176, 232), rgb(252, 216, 228), rgb(170, 166, 214), rgb(120, 176, 110), rgb(108, 178, 82), rgb(156, 118, 92)},
};
struct Look { float w[BIOME_COUNT]; Pal p; };

// ================================================================ finds
struct FindDef { const char* name; uint8_t biome; };
const FindDef FINDS[] = {
  {"Acorn", MEADOW}, {"Four leaf clover", MEADOW}, {"Dandelion puff", MEADOW},
  {"Pinecone", PINES}, {"Blue feather", PINES}, {"Red mushroom", PINES},
  {"Old coin", RUINS}, {"Rune stone", RUINS}, {"Carved tile", RUINS},
  {"Spiral shell", LAKE}, {"Smooth pebble", LAKE}, {"Dragonfly wing", LAKE},
  {"Cherry pair", CHERRY}, {"Petal charm", CHERRY}, {"Blossom", CHERRY},
};
const int FIND_COUNT = 15;

// ================================================================ state
struct Bit { float x, y, vx, vy, life, ph; uint8_t kind; uint16_t col; };
enum BitKind { B_PETAL, B_LEAF, B_SNOW, B_FIREFLY, B_SPARK, B_HEART, B_ZZZ, B_GROW, B_RAIN, B_SPLASH, B_RIPPLE, B_ITEM };
const int MAXBITS = 90;

enum Mode { FREE, TEND, SEASON, EAT, PET, PLAY, SLEEPY, SLEEP, WAKE, CHEER, PICKUP, JOURNAL };

struct Tree { float wx; float g; uint8_t seed; uint8_t used; };
const int MAXTREES = 24;

enum CritterType { RABBIT, FOX, DEER, BIRD, DUCK };
enum CritterState { C_IDLE, C_FLEE, C_FOLLOW, C_WATCH, C_GONE };
struct Critter { uint8_t type, state; float wx, y, vx, vy, t; int facing; bool active; };
const int MAXCRIT = 4;

struct State {
  int species = 6;
  float camX = 0;
  bool walking = false;
  uint32_t walkUntil = 0, restUntil = 0;
  Anim anim = A_IDLE; int frame = 0; uint32_t frameStart = 0; bool loopAnim = true;
  int facing = 1;
  Mode mode = FREE; uint32_t modeUntil = 0;
  float season = 0;
  float night = 0;                   // what's shown
  float fullness = 0.7f;
  uint32_t lastInput = 0;
  bool berry = false; float berryX = 0, berryY = 0, berryVy = 0;
  uint32_t labelUntil = 0; char label[28] = "";
  Bit bits[MAXBITS];
  Tree trees[MAXTREES];
  int tending = -1;                  // which tree we're growing
  Critter crit[MAXCRIT];
  uint16_t found[FIND_COUNT] = {0};
  float walkedSinceFind = 0, nextFindAt = 1400;
  bool findOut = false; float findWx = 0; int findIdx = 0;
  int journalSel = 0;
  // real world (filled in by the .ino when Wi-Fi works)
  bool timeOK = false; float hour = 12, sunrise = 7, sunset = 17.5f;
  int weather = -1;                  // Open-Meteo weather code, -1 = unknown
  bool wifiOK = false; bool wifiSetup = false;
  // weather shown
  float rain = 0, rainGoal = 0, wet = 0, fog = 0, cloudy = 0, snowWx = 0, flash = 0;
  uint32_t rainbowUntil = 0, nextShower = 600000, showerEnd = 0;
} S;

uint32_t now = 0;
const Species& sp() { return SPECIES[S.species]; }

void play(Anim a, bool loop = true) {
  if (S.anim != a) { S.anim = a; S.frame = 0; S.frameStart = now; }
  S.loopAnim = loop;
}
void setMode(Mode m, uint32_t ms = 0) { S.mode = m; S.modeUntil = ms ? now + ms : 0; }
void showLabel(const char* t, uint32_t ms = 1600) { strncpy(S.label, t, 27); S.label[27] = 0; S.labelUntil = now + ms; }
void addBit(uint8_t kind, float x, float y, float vx, float vy, float life, uint16_t col) {
  for (auto& b : S.bits) if (b.life <= 0) { b = {x, y, vx, vy, life, (float)(random(628)) / 100.0f, kind, col}; return; }
}
float gremletWx() { return S.camX + GX; }

const char* seasonName(float s) {
  static const char* const N[] = {"Spring", "Summer", "Autumn", "Winter"};
  int i = ((int)floorf(s + 0.5f)) % 4; if (i < 0) i += 4; return N[i];
}
void seasonW(float s, float w[4]) {
  float t = fmodf(s, 4.0f); if (t < 0) t += 4;
  int a = (int)t; float f = smooth(t - a);
  for (int i = 0; i < 4; i++) w[i] = 0;
  w[a % 4] += 1 - f; w[(a + 1) % 4] += f;
}
C3 vegSeason(C3 c, const float sw[4]) {
  C3 spring = mix(c, rgb(150, 214, 96), 0.35f), autumn = mix(c, rgb(206, 120, 44), 0.72f), winter = mix(c, rgb(232, 240, 250), 0.85f);
  return {spring.r * sw[0] + c.r * sw[1] + autumn.r * sw[2] + winter.r * sw[3],
          spring.g * sw[0] + c.g * sw[1] + autumn.g * sw[2] + winter.g * sw[3],
          spring.b * sw[0] + c.b * sw[1] + autumn.b * sw[2] + winter.b * sw[3]};
}
Look lookAt(float worldX) {
  Look L;
  float pos = wrapLoop(worldX) / BIOME_LEN;
  int a = (int)floorf(pos) % BIOME_COUNT; float f = pos - floorf(pos);
  int b = (a + 1) % BIOME_COUNT;
  float t = smooth((f - 0.72f) / 0.28f);
  for (int k = 0; k < BIOME_COUNT; k++) L.w[k] = 0;
  L.w[a] += 1 - t; L.w[b] += t;
  const Pal &A = PALS[a], &B = PALS[b];
  L.p = {mix(A.skyTop, B.skyTop, t), mix(A.skyBot, B.skyBot, t), mix(A.far, B.far, t), mix(A.mid, B.mid, t), mix(A.grass, B.grass, t), mix(A.soil, B.soil, t)};
  return L;
}
int biomeAt(float worldX) { return (int)floorf(wrapLoop(worldX) / BIOME_LEN) % BIOME_COUNT; }

// ---------------------------------------------------------------- daylight from the real clock
struct Daylight { float night, golden; float sunT; };   // sunT 0..1 across the day sky
Daylight daylight() {
  Daylight d = {0, 0, 0.5f};
  if (!S.timeOK) return d;
  float h = S.hour, sr = S.sunrise, ss = S.sunset;
  float dawn = smooth((h - (sr - 0.6f)) / 1.0f), dusk = smooth((h - (ss - 0.4f)) / 1.0f);
  d.night = clamp01(h < 12 ? 1 - dawn : dusk);
  float gs = expf(-powf((h - sr) / 0.7f, 2)), ge = expf(-powf((h - ss) / 0.7f, 2));
  d.golden = fmaxf(gs, ge);
  d.sunT = clamp01((h - sr) / fmaxf(1, ss - sr));
  return d;
}

// ================================================================ trees on the trail
int treeNear(float wx, float range) {
  float x = wrapLoop(wx);
  int best = -1; float bd = range;
  for (int i = 0; i < MAXTREES; i++) if (S.trees[i].used) {
    float d = fabsf(S.trees[i].wx - x); d = fminf(d, LOOP - d);
    if (d < bd) { bd = d; best = i; }
  }
  return best;
}
int plantTree(float wx) {
  int slot = -1;
  for (int i = 0; i < MAXTREES; i++) if (!S.trees[i].used) { slot = i; break; }
  if (slot < 0) {   // full: the smallest tree gives way
    float sm = 9; for (int i = 0; i < MAXTREES; i++) if (S.trees[i].g < sm) { sm = S.trees[i].g; slot = i; }
  }
  S.trees[slot] = {wrapLoop(wx), 0, (uint8_t)random(256), 1};
  return slot;
}
int treesPlanted() { int n = 0; for (auto& t : S.trees) n += t.used; return n; }

// ================================================================ input (called by the .ino)
void wake() {
  S.lastInput = now;
  if (S.mode == SLEEP || S.mode == SLEEPY) { setMode(WAKE, 900); play(A_WAKE, false); }
}

void growTurn(int detents) {        // knob clockwise
  if (S.mode == JOURNAL) { S.journalSel = (S.journalSel + detents) % FIND_COUNT; return; }
  wake();
  if (S.mode == WAKE) return;
  float spot = gremletWx() + 36;
  int t = S.tending >= 0 ? S.tending : treeNear(spot, 34);
  if (t < 0) { t = plantTree(spot); showLabel("Planted a bonsai", 1300);
    for (int k = 0; k < 8; k++) addBit(B_LEAF, GX + 36 + random(-8, 9), GROUND - 4, random(-20, 21), -random(10, 40), 0.8f, c565(rgb(120, 90, 60))); }
  S.tending = t;
  Tree& tr = S.trees[t];
  float before = tr.g;
  tr.g = clamp01(tr.g + 0.03f * detents);
  S.walking = false; S.facing = 1;
  setMode(TEND, 1400); play(A_PET);
  float tx = tr.wx - wrapLoop(S.camX); if (tx < -LOOP / 2) tx += LOOP; if (tx > LOOP / 2) tx -= LOOP;
  for (int k = 0; k < 3; k++) addBit(B_GROW, tx + random(-14, 15), GROUND - 8 - tr.g * 46 + random(-6, 6), random(-10, 11), -random(10, 30), 1.0f, 0x7FE8);
  if (before < 1 && tr.g >= 1) {
    setMode(CHEER, 2600); play(A_DANCE); showLabel("Fully grown!", 2200);
    for (int k = 0; k < 14; k++) addBit(B_SPARK, tx + random(-30, 31), GROUND - 60 + random(-20, 20), random(-20, 21), -random(10, 40), 1.4f, 0xFFE0);
  }
}

void seasonTurn(int detents) {      // knob counterclockwise
  if (S.mode == JOURNAL) { S.journalSel = ((S.journalSel - detents) % FIND_COUNT + FIND_COUNT) % FIND_COUNT; return; }
  wake();
  if (S.mode == WAKE) return;
  const char* before = seasonName(S.season);
  S.season += 0.04f * detents;
  if (S.season >= 4) S.season -= 4;
  S.walking = false;
  setMode(SEASON, 1100); play(A_LOOK);
  if (strcmp(before, seasonName(S.season)) != 0) showLabel(seasonName(S.season));
}

void feed() {                        // knob press
  if (S.mode == JOURNAL) { setMode(FREE); return; }
  wake();
  if (S.berry || S.mode == SLEEP) return;
  S.berry = true; S.berryX = GX + 30; S.berryY = GROUND - 70; S.berryVy = 0;
  int t = treeNear(gremletWx() + 36, 70);
  if (t >= 0 && S.trees[t].g > 0.5f) { float tx = S.trees[t].wx - wrapLoop(S.camX); if (tx < -LOOP / 2) tx += LOOP; S.berryX = tx; S.berryY = GROUND - 14 - S.trees[t].g * 36; S.berryVy = -40; }
  S.walking = false;
}

void pet() {
  if (S.mode == JOURNAL) { setMode(FREE); return; }
  wake(); if (S.mode == WAKE || S.mode == SLEEP) return;
  setMode(PET, 1600); play(A_PET); S.walking = false; S.facing = 1;
  for (int k = 0; k < 4; k++) addBit(B_HEART, GX + random(-14, 15), GROUND - 56, random(-8, 9), -random(14, 26), 1.3f, 0xF96D);
}

void dance() {
  if (S.mode == JOURNAL) { setMode(FREE); return; }
  wake(); if (S.mode == WAKE || S.mode == SLEEP) return;
  setMode(PLAY, 2400); play(A_DANCE); S.walking = false; S.facing = 1;
  for (int k = 0; k < 8; k++) addBit(B_SPARK, GX + random(-24, 25), GROUND - 40 + random(-20, 10), random(-16, 17), -random(10, 30), 1.1f, 0xFFE0);
  S.fullness = fmaxf(0, S.fullness - 0.02f);
}

void nextGremlet() {
  if (S.mode == JOURNAL) { setMode(FREE); return; }
  wake();
  for (int k = 0; k < 16; k++) addBit(B_LEAF, GX + random(-20, 21), GROUND - 30 + random(-20, 15), random(-30, 31), -random(10, 40), 1.0f, c565(rgb(120, 200, 90)));
  S.species = (S.species + 1) % SPECIES_COUNT;
  setMode(FREE); play(A_WAVE, false); S.walking = false; S.restUntil = now + 1500;
  showLabel(sp().name, 1400);
}

void openJournal() { wake(); S.walking = false; setMode(JOURNAL); play(A_IDLE); }

// ================================================================ critters
void spawnCritter() {
  int free = -1;
  for (int i = 0; i < MAXCRIT; i++) if (!S.crit[i].active) { free = i; break; }
  if (free < 0) return;
  float wx = S.camX + W + 30 + random(80);
  int bio = biomeAt(wx);
  static const uint8_t pick[BIOME_COUNT][3] = {{RABBIT, BIRD, RABBIT}, {DEER, FOX, BIRD}, {FOX, BIRD, RABBIT}, {DUCK, DUCK, BIRD}, {DEER, RABBIT, BIRD}};
  uint8_t type = pick[bio][random(3)];
  if (type == DUCK && lookAt(wx).w[LAKE] < 0.6f) type = BIRD;
  Critter& c = S.crit[free];
  c = {type, C_IDLE, wx, (float)GROUND, 0, 0, 0, -1, true};
  if (type == BIRD) c.y = GROUND - (random(2) ? 0 : 0);
  if (type == DUCK) c.y = GROUND - 7;
}

void updateCritters(float dt) {
  static float spawnT = 0;
  spawnT -= dt;
  if (spawnT <= 0 && S.walking) { spawnT = 6 + random(10); if (random(3) > 0) spawnCritter(); }
  float gx = gremletWx();
  for (auto& c : S.crit) if (c.active) {
    c.t += dt;
    float d = c.wx - gx;
    switch (c.type) {
      case RABBIT:
        if (c.state == C_IDLE && d < 70) { c.state = C_FLEE; c.facing = 1; c.vx = 70; }
        if (c.state == C_FLEE) { c.wx += c.vx * dt; float hop = fmodf(c.t * 3.2f, 1.0f); c.y = GROUND - sinf(hop * 3.14159f) * 9; }
        break;
      case FOX:
        if (c.state == C_IDLE && d < 60) { c.state = C_FOLLOW; c.t = 0; c.facing = 1; }
        if (c.state == C_FOLLOW) {   // trots along behind the Gremlet for a while
          float target = gx - 46;
          c.wx += (target - c.wx) * fminf(1, dt * 2);
          if (c.t > 10) { c.state = C_FLEE; c.facing = -1; c.vx = -60; }
        }
        if (c.state == C_FLEE) c.wx += c.vx * dt;
        break;
      case DEER:
        if (c.state == C_IDLE && d < 110) { c.state = C_WATCH; c.t = 0; c.facing = -1; }
        if (c.state == C_WATCH && (c.t > 2.2f || d < 50)) { c.state = C_FLEE; c.facing = 1; c.vx = 85; c.t = 0; }
        if (c.state == C_FLEE) { c.wx += c.vx * dt; float b = fmodf(c.t * 2.2f, 1.0f); c.y = GROUND - sinf(b * 3.14159f) * 10; }
        break;
      case BIRD:
        if (c.state == C_IDLE && d < 55) { c.state = C_FLEE; c.facing = 1; c.vx = 60; c.vy = -45; }
        if (c.state == C_FLEE) { c.wx += c.vx * dt; c.y += c.vy * dt; c.vy -= 6 * dt; }
        break;
      case DUCK:
        c.wx += sinf(c.t * 0.4f) * 6 * dt; c.y = GROUND - 7 + sinf(c.t * 2) * 0.6f;
        c.facing = cosf(c.t * 0.4f) > 0 ? 1 : -1;
        break;
    }
    float sx = c.wx - S.camX;
    if (sx < -80 || sx > W + 200 || c.y < -20) c.active = false;
  }
}

// ================================================================ update
void update(float dt) {
  if (S.mode == JOURNAL) return;
  Daylight dl = daylight();

  if (S.modeUntil && now > S.modeUntil) {
    if (S.mode == SLEEPY) { setMode(SLEEP); play(A_SLEEP); }
    else { setMode(FREE); play(A_IDLE); S.facing = 1; S.restUntil = now + 900; S.tending = -1; }
  }

  // walking along by itself
  if (S.mode == FREE && !S.berry) {
    if (S.walking && now > S.walkUntil) { S.walking = false; S.restUntil = now + 1800 + random(3500); play(random(3) ? A_IDLE : A_LOOK); }
    else if (!S.walking && now > S.restUntil) { S.walking = true; S.walkUntil = now + 5000 + random(8000); S.facing = 1; play(A_WALK); }
    if (S.walking) {
      float spd = 24 * (1 - S.rain * 0.25f);
      S.camX += spd * dt; S.walkedSinceFind += spd * dt;
    } else if (S.anim != A_IDLE && S.anim != A_LOOK && S.anim != A_WAVE) play(A_IDLE);
    if (S.anim == A_WAVE && S.frame >= sp().tags[A_WAVE][1] - sp().tags[A_WAVE][0]) play(A_IDLE);
  }

  // something shiny on the path
  if (!S.findOut && S.walkedSinceFind > S.nextFindAt) {
    S.findOut = true; S.findWx = S.camX + W + 20;
    int bio = biomeAt(S.findWx);
    S.findIdx = bio * 3 + random(3);
  }
  if (S.findOut) {
    float d = S.findWx - gremletWx();
    if (d < -40) S.findOut = false;
    else if (d < 18 && S.mode == FREE) {
      S.findOut = false; S.walkedSinceFind = 0; S.nextFindAt = 1800 + random(2400);
      S.found[S.findIdx]++;
      S.walking = false; setMode(PICKUP, 1700); play(A_REACT);
      char buf[28]; snprintf(buf, sizeof buf, "Found: %s", FINDS[S.findIdx].name); showLabel(buf, 2200);
      addBit(B_ITEM, GX + 14, GROUND - 10, 0, -26, 1.6f, (uint16_t)S.findIdx);
      for (int k = 0; k < 6; k++) addBit(B_SPARK, GX + 14 + random(-10, 11), GROUND - 10 + random(-6, 4), random(-16, 17), -random(10, 30), 0.9f, 0xFFE0);
    }
  }

  // berry
  if (S.berry) {
    S.berryVy += 260 * dt; S.berryY += S.berryVy * dt;
    S.berryX += ((GX + 18) - S.berryX) * fminf(1, dt * 1.5f);
    if (S.berryY >= GROUND - 6) {
      S.berry = false; setMode(EAT, 1500); play(A_REACT); S.facing = 1;
      S.fullness = fminf(1, S.fullness + 0.25f);
      for (int k = 0; k < 3; k++) addBit(B_HEART, GX, GROUND - 56, random(-8, 9), -random(14, 26), 1.2f, 0xF96D);
    }
  }

  // sleepy after a minute alone (at real night, sooner)
  uint32_t sleepAfter = dl.night > 0.6f ? 30000 : 60000;
  if (S.mode == FREE && !S.berry && now - S.lastInput > sleepAfter) { S.walking = false; setMode(SLEEPY, 2400); play(A_YAWN, false); }
  float nightGoal = S.timeOK ? fmaxf(dl.night, (S.mode == SLEEP || S.mode == SLEEPY) ? 0.35f : 0) : ((S.mode == SLEEP || S.mode == SLEEPY) ? 1 : 0);
  S.night += (nightGoal - S.night) * fminf(1, dt * 0.8f);
  // keep the numbers small, but only while the screen is off so nothing jumps while you watch
  if (S.mode == SLEEP && now - S.lastInput > 250000 && S.camX > LOOP * 4) S.camX -= floorf(S.camX / LOOP) * LOOP;
  if (S.mode == SLEEP && random(1000) < 1.0f * dt * 1000) addBit(B_ZZZ, GX + 12, GROUND - 60, 5, -9, 2.6f, 0);

  // hunger: full to empty in about 8 hours
  S.fullness = fmaxf(0, S.fullness - dt / (8 * 3600.0f));

  // weather: real when Wi-Fi works, otherwise a passing shower now and then
  int wc = S.weather;
  float rg = 0, fg = 0, cl = 0, sn = 0;
  if (wc >= 0) {
    if (wc == 2) cl = 0.3f; if (wc == 3) cl = 0.6f;
    if (wc == 45 || wc == 48) { fg = 0.8f; cl = 0.5f; }
    if (wc >= 51 && wc <= 57) { rg = 0.3f; cl = 0.6f; }
    if ((wc >= 61 && wc <= 67) || (wc >= 80 && wc <= 82)) { rg = wc == 65 || wc == 82 ? 1.0f : 0.6f; cl = 0.75f; }
    if ((wc >= 71 && wc <= 77) || wc == 85 || wc == 86) { sn = 1; cl = 0.6f; }
    if (wc >= 95) { rg = 1; cl = 0.9f; }
  } else {
    if (now > S.nextShower && S.showerEnd == 0) S.showerEnd = now + 70000 + random(60000);
    if (S.showerEnd && now < S.showerEnd) { rg = 0.7f; cl = 0.7f; }
    if (S.showerEnd && now >= S.showerEnd) { S.showerEnd = 0; S.nextShower = now + 900000 + random(1200000); }
  }
  bool wasRaining = S.rain > 0.3f;
  S.rain += (rg - S.rain) * fminf(1, dt * 0.3f);
  S.fog += (fg - S.fog) * fminf(1, dt * 0.2f);
  S.cloudy += (cl - S.cloudy) * fminf(1, dt * 0.3f);
  S.snowWx += (sn - S.snowWx) * fminf(1, dt * 0.3f);
  S.wet = clamp01(S.wet + (S.rain > 0.2f ? dt * 0.05f : -dt * 0.004f));
  if (wasRaining && S.rain <= 0.3f && dl.night < 0.4f && S.night < 0.4f) S.rainbowUntil = now + 120000;
  if (wc >= 95 && random(10000) < 4) S.flash = 1;
  S.flash = fmaxf(0, S.flash - dt * 3);

  // seasonal weather and rain particles
  float sw[4]; seasonW(S.season, sw);
  int bio = biomeAt(gremletWx());
  float petals = sw[0] * 1.5f + (bio == CHERRY ? sw[0] * 4 + sw[1] : 0);
  if (random(1000) < petals * dt * 1000) addBit(B_PETAL, random(W + 40), -4, -random(8, 20), random(10, 22), 8, c565(rgb(255, 190, 214)));
  if (random(1000) < sw[2] * 3 * dt * 1000) addBit(B_LEAF, random(W + 40), -4, -random(10, 26), random(14, 26), 8, random(2) ? c565(rgb(232, 128, 40)) : c565(rgb(214, 70, 40)));
  float snowRate = sw[3] * 9 + S.snowWx * 14;
  if (random(1000) < snowRate * dt * 1000) addBit(B_SNOW, random(W + 20), -3, -random(2, 8), random(10, 20), 10, 0xFFFF);
  if (S.night > 0.5f && S.rain < 0.3f && random(1000) < 1.5f * dt * 1000) addBit(B_FIREFLY, random(W), 60 + random(50), 0, 0, 6, 0xFFE8);
  int drops = (int)(S.rain * 60 * dt + hashf(now, 3)); for (int k = 0; k < drops; k++) addBit(B_RAIN, random(W + 30), -5 - random(20), -30, 220 + random(60), 2, 0);

  float scroll = S.walking ? 24 : 0;
  for (auto& b : S.bits) if (b.life > 0) {
    b.life -= dt; b.ph += dt * 3;
    switch (b.kind) {
      case B_PETAL: case B_LEAF: b.x += (b.vx + sinf(b.ph) * 12 - scroll) * dt; b.y += b.vy * dt; if (b.y > GROUND + 10) b.life = 0; break;
      case B_SNOW: b.x += (b.vx + sinf(b.ph) * 5 - scroll) * dt; b.y += b.vy * dt; if (b.y > H) b.life = 0; break;
      case B_FIREFLY: b.x += sinf(b.ph * 0.7f) * 8 * dt; b.y += cosf(b.ph * 0.5f) * 6 * dt; break;
      case B_RAIN: {
        b.x += b.vx * dt; b.y += b.vy * dt;
        int fl = GROUND + 2 + (int)((b.vy - 220) / 60.0f * 14);
        if (b.y >= fl) {
          b.life = 0;
          Look L = lookAt(S.camX + b.x);
          bool water = L.w[LAKE] > 0.5f && b.y < GROUND + 4;
          addBit(water || random(3) == 0 ? B_RIPPLE : B_SPLASH, b.x, (float)fl, 0, 0, 0.5f, 0);
        }
        break; }
      case B_SPLASH: case B_RIPPLE: b.x -= scroll * dt; break;
      default: b.x += b.vx * dt; b.y += b.vy * dt; b.vy *= 0.98f; break;
    }
  }

  updateCritters(dt);

  // animation frames
  const Species& s = sp();
  int from = s.tags[S.anim][0], to = s.tags[S.anim][1];
  uint16_t dur = pgm_read_word(&s.dur[from + S.frame]);
  if (now - S.frameStart >= dur) { S.frameStart = now; if (from + S.frame < to) S.frame++; else if (S.loopAnim) S.frame = 0; }
}

// ================================================================ drawing helpers
GFXcanvas16* cv;
Daylight DL;
inline void px(int x, int y, uint16_t c) { if (x >= 0 && x < W && y >= 0 && y < H) cv->drawPixel(x, y, c); }
inline void stipple(int x, int y, int w, int h, uint16_t c, int phase = 0) {
  for (int yy = y; yy < y + h; yy++) for (int xx = x + ((yy + phase) & 1); xx < x + w; xx += 2) px(xx, yy, c);
}
// light: night, golden hour and clouds all tint the world
C3 lit(C3 c, float amount = 0.75f) {
  c = mix(c, mix(c, rgb(255, 170, 110), 0.5f), DL.golden * 0.35f * (1 - S.night));
  c = mix(c, mix(c, rgb(150, 156, 170), 0.6f), S.cloudy * 0.45f);
  return mix(c, mix(shade(c, 0.25f), rgb(18, 24, 60), 0.5f), S.night * amount);
}

// tiny pixel art: rows of characters, each mapped to a color
struct PixMap { uint8_t w, h; const char* const* rows; };
void drawMap(const PixMap& m, int cx, int bottom, int scale, bool flip, const char* keys, const C3* cols, int ncol) {
  int left = cx - m.w * scale / 2, top = bottom - m.h * scale;
  for (int y = 0; y < m.h; y++) for (int x = 0; x < m.w; x++) {
    char ch = m.rows[y][flip ? m.w - 1 - x : x];
    if (ch == '.') continue;
    const char* k = strchr(keys, ch); if (!k) continue;
    cv->fillRect(left + x * scale, top + y * scale, scale, scale, c565(lit(cols[k - keys], 0.65f)));
  }
}

// ================================================================ the world
void drawSky(const Look& L, const float sw[4]) {
  C3 top = L.p.skyTop, bot = L.p.skyBot;
  top = mix(top, rgb(176, 188, 206), sw[3] * 0.45f); bot = mix(bot, rgb(226, 232, 240), sw[3] * 0.5f);
  bot = mix(bot, rgb(252, 196, 150), sw[2] * 0.3f);
  bot = mix(bot, rgb(255, 160, 120), DL.golden * 0.6f * (1 - S.night * 0.5f));
  top = mix(top, rgb(120, 110, 170), DL.golden * 0.4f);
  top = mix(top, rgb(130, 138, 150), S.cloudy * 0.6f); bot = mix(bot, rgb(186, 190, 198), S.cloudy * 0.6f);
  top = mix(top, mix(shade(top, 0.2f), rgb(10, 14, 40), 0.6f), S.night * 0.95f);
  bot = mix(bot, mix(shade(bot, 0.3f), rgb(28, 30, 70), 0.5f), S.night * 0.9f);
  if (S.flash > 0) { top = mix(top, rgb(255, 255, 255), S.flash * 0.7f); bot = mix(bot, rgb(255, 255, 255), S.flash * 0.7f); }
  for (int y = 0; y < GROUND; y += 3) cv->fillRect(0, y, W, 3, c565(mix(top, bot, (float)y / GROUND)));
  // stars
  if (S.night > 0.2f && S.cloudy < 0.6f) for (int i = 0; i < 46; i++) {
    int x = hash32(i, 7) % W, y = hash32(i, 8) % 72;
    if ((hash32(i + now / 400, 9) & 7) != 0) px(x, y, c565(mix(top, rgb(255, 255, 230), S.night * (1 - S.cloudy))));
  }
  // sun and moon travel across the sky with the real clock
  if (S.cloudy < 0.85f) {
    float t = S.timeOK ? DL.sunT : 0.75f;
    int sx = 24 + (int)(t * 192), sy = 46 - (int)(sinf(t * 3.14159f) * 30);
    C3 sun = mix(rgb(255, 244, 196), rgb(255, 170, 110), DL.golden);
    if (S.night < 0.6f) { cv->fillCircle(sx, sy, 10, c565(mix(bot, sun, 0.3f))); cv->fillCircle(sx, sy, 7, c565(sun)); }
    if (S.night > 0.4f) { int mx = S.timeOK ? 240 - sx : 190, my = S.timeOK ? sy : 22;
      cv->fillCircle(mx, my, 7, c565(mix(top, rgb(236, 240, 255), S.night))); cv->fillCircle(mx + 3, my - 2, 6, c565(mix(top, bot, 0.12f))); }
  }
  // rainbow after the rain
  if (now < S.rainbowUntil && S.night < 0.4f) {
    float a = clamp01((S.rainbowUntil - now) / 30000.0f) * 0.55f;
    static const C3 RB[] = {rgb(240, 80, 80), rgb(250, 160, 60), rgb(250, 230, 90), rgb(110, 210, 110), rgb(90, 160, 240), rgb(150, 110, 220)};
    for (int k = 0; k < 6; k++) {
      C3 c = RB[k]; int r = 88 - k * 3;
      for (int ang = 0; ang <= 360; ang++) {
        float rad = ang * 3.14159f / 360;
        for (int dr = 0; dr < 3; dr++) {
          int x = 120 + (int)(cosf(rad) * (r - dr)), y = GROUND + 6 - (int)(sinf(rad) * (r - dr));
          if (x < 0 || x >= W || y < 0 || y >= GROUND) continue;
          C3 under = from565(cv->getPixel(x, y)); px(x, y, c565(mix(under, c, a)));
        }
      }
    }
  }
  // clouds drift; more and greyer when it's cloudy
  C3 cloud = lit(mix(mix(rgb(255, 255, 255), bot, 0.2f), rgb(150, 154, 166), S.cloudy * 0.6f), 0.8f);
  for (int i = 0; i < 9; i++) {
    float grow = i < 4 ? 1 : clamp01(S.cloudy * 5 - (i - 4));   // extra clouds swell in slowly as it clouds over
    if (grow <= 0.02f) continue;
    float cx = fmodf(hashf(i, 3) * 400 - S.camX * 0.08f - now / 900.0f, 320); if (cx < 0) cx += 320; cx -= 40;
    int cy = 14 + hash32(i, 4) % 34;
    float big = (6 + S.cloudy * 4) * grow;
    for (int k = 0; k < 4; k++) cv->fillCircle(cx + k * 9 - 13, cy + (k % 2 ? -3 : 0), (int)(big + (k % 2) * 2 * grow), c565(shade(cloud, k == 0 ? 0.93f : 1)));
  }
}

void drawFar(const Look& L, const float sw[4]) {
  uint16_t snow = c565(lit(rgb(240, 246, 252)));
  float snowAmt = 0.25f + sw[3] * 0.6f;
  for (int x = 0; x < W; x++) {
    float wx = S.camX * 0.12f + x;
    Look here = lookAt(wx / 0.12f);          // each mountain keeps its own color as it slides by
    C3 c = lit(mix(here.p.far, here.p.skyBot, 0.15f));
    c = mix(c, lit(here.p.skyBot), S.fog * 0.5f);
    float n = vnoise(wx / 38.0f, 11) * 0.65f + vnoise(wx / 13.0f, 12) * 0.35f;
    int top = 40 + (int)((1 - n) * 34);
    cv->drawFastVLine(x, top, GROUND - top, c565(c));
    int cap = (int)((60 - top) * snowAmt); if (cap > 0) cv->drawFastVLine(x, top, cap, snow); else px(x, top, c565(mix(c, rgb(255, 255, 255), 0.15f)));
  }
}

void drawMid(const Look& L, const float sw[4]) {
  for (int x = 0; x < W; x++) {
    float wx = S.camX * 0.4f + x;
    Look here = lookAt(wx / 0.4f);           // color and shape come from this spot, so nothing changes while you watch
    C3 c = lit(mix(vegSeason(here.p.mid, sw), here.p.far, 0.25f));
    c = mix(c, lit(here.p.skyBot), S.fog * 0.35f);
    uint16_t col = c565(c), dark = c565(shade(c, 0.82f));
    int top = 74 + (int)((1 - vnoise(wx / 46.0f, 21)) * 22);
    float pw = here.w[PINES];
    if (pw > 0.05f) {
      int k = (int)floorf(wx / 9.0f); float f = wx / 9.0f - k;
      float h = (14 + hashf(k, 22) * 18) * lookAt(k * 9.0f / 0.4f).w[PINES];
      int tip = top - (int)(h * (1 - fabsf(f - 0.5f) * 2));
      if (tip < top) cv->drawFastVLine(x, tip, top - tip, dark);
    }
    {
      int k = (int)floorf(wx / 70.0f); float f = wx / 70.0f - k;
      if (lookAt(k * 70.0f / 0.4f).w[RUINS] > 0.5f && hashf(k, 23) > 0.6f && f > 0.4f && f < 0.52f) { int th = 22 + hash32(k, 24) % 14; cv->drawFastVLine(x, top - th, th, dark); }
    }
    cv->drawFastVLine(x, top, GROUND - top, col);
  }
  // low mist over the hills, set by each spot so it slides along with them
  int offI = (int)floorf(S.camX * 0.4f);
  for (int x = 0; x < W; x++) {
    Look here = lookAt((offI + x) / 0.4f);
    float mist = here.w[PINES] * 0.9f + here.w[LAKE] * 0.4f + S.fog;
    if (mist <= 0.1f) continue;
    int h = (int)(10 * fminf(2, mist));
    uint16_t mc = c565(lit(mix(here.p.skyBot, rgb(255, 255, 255), 0.4f)));
    for (int y = 86 + ((offI + x + 86) & 1); y < 86 + h; y += 2) px(x, y, mc);
  }
}

void drawTreeline(const Look& L, const float sw[4]) {
  float spacing = 13, off = S.camX * 0.68f;
  // the dark band behind the trees, colored column by column
  for (int x = 0; x < W; x++) {
    Look here = lookAt((off + x) / 0.68f);
    C3 base = mix(vegSeason(mix(here.p.mid, here.p.grass, 0.4f), sw), rgb(246, 168, 200), here.w[CHERRY] * (sw[0] + sw[1] * 0.2f) * 0.85f);
    C3 c = mix(lit(mix(base, here.p.far, 0.12f)), lit(here.p.skyBot), S.fog * 0.3f);
    cv->drawFastVLine(x, 104, GROUND - 104, c565(shade(c, 0.85f)));
  }
  int first = (int)floorf((off - 20) / spacing), last = (int)floorf((off + W + 20) / spacing);
  for (int i = first; i <= last; i++) {
    int sx = (int)floorf(i * spacing - off);
    Look here = lookAt(i * spacing / 0.68f);  // every tree keeps its own kind and color
    if (hashf(i, 71) > 1 - here.w[LAKE] * 0.9f) continue;
    C3 base = mix(vegSeason(mix(here.p.mid, here.p.grass, 0.4f), sw), rgb(246, 168, 200), here.w[CHERRY] * (sw[0] + sw[1] * 0.2f) * 0.85f);
    C3 c = mix(lit(mix(base, here.p.far, 0.12f)), lit(here.p.skyBot), S.fog * 0.3f);
    uint16_t dk = c565(shade(c, 0.85f)), md = c565(c), lt = c565(mix(c, rgb(255, 255, 220), 0.15f));
    int r = 6 + hash32(i, 72) % 6, by = 100 + hash32(i, 73) % 5;
    if (hashf(i, 74) < here.w[PINES] && (i & 1)) { cv->fillTriangle(sx - r, by + 4, sx + r, by + 4, sx, by - r * 2, dk); continue; }
    cv->fillCircle(sx, by, r, dk); cv->fillCircle(sx - 2, by - 2, r - 2, md); px(sx - 3, by - r + 1, lt); px(sx - 4, by - r + 2, lt);
    if (sw[3] > 0.4f) cv->drawFastHLine(sx - r + 2, by - r + 1, r, c565(lit(rgb(244, 248, 255))));
  }
}

int lakeTop(const Look& L) { return GROUND - 2 - (int)(17 * L.w[LAKE]); }

void drawLake(const Look& L, const float sw[4]) {
  if (lookAt(S.camX).w[LAKE] < 0.02f && lookAt(S.camX + W).w[LAKE] < 0.02f && L.w[LAKE] < 0.02f) return;
  C3 water0 = mix(rgb(70, 150, 200), rgb(200, 220, 236), sw[3] * 0.7f);
  C3 water = lit(mix(water0, rgb(150, 200, 240), 0.3f));
  uint16_t* buf = cv->getBuffer();
  uint16_t glint = c565(mix(water, rgb(255, 255, 255), 0.55f)), ice = c565(lit(rgb(236, 244, 252)));
  for (int x = 0; x < W; x++) {
    Look here = lookAt(S.camX + x);
    float w = here.w[LAKE];
    if (w < 0.03f) continue;
    C3 water = lit(mix(water0, here.p.skyTop, 0.3f));   // this patch of water keeps its own tint
    int top = GROUND - 2 - (int)(17 * w);
    // reflection: the world above, flipped and rippled, tinted by the water
    for (int y = top; y < GROUND; y++) {
      int src = top - (y - top) * 2 - 1; if (src < 0) src = 0;
      int wob = (int)(sinf(y * 0.9f + now / 260.0f) * (1 + S.rain * 2));
      int sxp = x + wob; if (sxp < 0) sxp = 0; if (sxp >= W) sxp = W - 1;
      C3 sc = from565(buf[src * W + sxp]);
      buf[y * W + x] = c565(mix(sc, water, 0.42f + (y - top) * 0.02f));
      if (sw[3] > 0.6f && ((x + y) & 1)) buf[y * W + x] = ice;   // frozen over
    }
  }
  // glints ride on the water and slide off the edges instead of jumping
  for (int i = 0; i < 14; i++) {
    float span = W + 30;
    float gxf = fmodf(hashf(i, 31) * span - now / 60.0f * 0.2f - S.camX * 0.95f, span); if (gxf < 0) gxf += span;
    int gx = (int)gxf - 15;
    float w = lookAt(S.camX + gx).w[LAKE]; if (w < 0.3f) continue;
    int top = GROUND - 2 - (int)(17 * w);
    int gy = top + 2 + hash32(i, 32) % max(1, GROUND - top - 3);
    cv->drawFastHLine(gx, gy, 3 + hash32(i, 33) % 4, glint);
  }
}

// props standing in the world
void drawProp(int sx, int kind, uint32_t h, const float sw[4], const Look& L) {
  int base = GROUND - 1;
  C3 green = vegSeason(L.p.grass, sw);
  switch (kind) {
    case 0: { C3 c = lit(shade(green, 0.85f));
      cv->fillCircle(sx, base - 5, 6, c565(c)); cv->fillCircle(sx + 6, base - 4, 5, c565(c)); cv->fillCircle(sx - 6, base - 3, 4, c565(shade(c, 0.9f)));
      px(sx - 2, base - 9, c565(mix(c, rgb(255, 255, 220), 0.2f)));
      if (sw[3] < 0.6f) { uint16_t fc = (h & 1) ? c565(lit(rgb(255, 220, 90))) : c565(lit(rgb(240, 120, 170)));
        px(sx - 3, base - 8, fc); px(sx + 4, base - 7, fc); px(sx + 1, base - 10, fc); }
      else cv->drawFastHLine(sx - 6, base - 10, 13, c565(lit(rgb(246, 250, 255))));
      break; }
    case 1: { int hgt = 34 + h % 20; C3 c = lit(mix(rgb(34, 96, 70), green, 0.25f));
      cv->fillRect(sx - 1, base - 6, 3, 6, c565(lit(rgb(96, 64, 40))));
      for (int t = 0; t < 3; t++) { int ty = base - 6 - t * (hgt / 4), hw = 12 - t * 3;
        cv->fillTriangle(sx - hw, ty, sx + hw, ty, sx, ty - hgt / 2, c565(shade(c, 1.0f - t * 0.06f)));
        cv->drawLine(sx, ty - hgt / 2, sx + hw, ty, c565(shade(c, 0.85f)));
        if (sw[3] > 0.3f) cv->drawLine(sx - hw / 2, ty - hgt / 4, sx, ty - hgt / 2, c565(lit(rgb(244, 248, 255)))); }
      break; }
    case 2: { int hgt = 26 + h % 22; C3 st = lit(rgb(156, 150, 140));
      cv->fillRect(sx - 5, base - hgt, 10, hgt, c565(st));
      cv->drawFastVLine(sx + 4, base - hgt, hgt, c565(shade(st, 0.8f)));
      cv->drawLine(sx - 2, base - hgt + 8, sx + 1, base - hgt + 14, c565(shade(st, 0.7f)));
      cv->fillRect(sx - 6, base - hgt - 3, 12, 4, c565(lit(vegSeason(rgb(90, 160, 70), sw))));
      for (int k = 0; k < 5; k++) px(sx - 5 + (h >> k) % 10, base - hgt + 1 + k * 3, c565(lit(vegSeason(rgb(80, 150, 60), sw))));
      break; }
    case 3: { C3 st = lit(rgb(150, 146, 136));
      cv->fillRect(sx - 2, base - 10, 4, 10, c565(st));
      cv->fillRect(sx - 4, base - 16, 8, 6, c565(st));
      cv->fillTriangle(sx - 7, base - 16, sx + 7, base - 16, sx, base - 22, c565(shade(st, 0.85f)));
      C3 glow = mix(rgb(90, 80, 60), rgb(255, 214, 110), 0.3f + S.night * 0.7f);
      cv->fillRect(sx - 2, base - 15, 4, 4, c565(glow));
      if (S.night > 0.3f) stipple(sx - 9, base - 22, 18, 16, c565(mix(rgb(40, 40, 60), rgb(255, 214, 110), S.night * 0.5f)), (h >> 3) & 1);
      break; }
    case 4: { C3 bark = lit(rgb(110, 74, 56));
      cv->fillRect(sx - 2, base - 22, 4, 22, c565(bark));
      cv->drawLine(sx, base - 16, sx - 8, base - 26, c565(bark)); cv->drawLine(sx, base - 18, sx + 9, base - 27, c565(bark));
      C3 c = rgb(250 * sw[0] + 96 * sw[1] + 226 * sw[2], 168 * sw[0] + 176 * sw[1] + 110 * sw[2], 200 * sw[0] + 86 * sw[1] + 50 * sw[2]);
      float leafy = 1 - sw[3];
      if (leafy > 0.15f) { C3 cc = lit(c); int r = 8 * leafy + 2;
        cv->fillCircle(sx - 7, base - 28, r, c565(shade(cc, 0.88f))); cv->fillCircle(sx + 8, base - 29, r, c565(shade(cc, 0.94f))); cv->fillCircle(sx, base - 34, r + 1, c565(cc));
        cv->fillCircle(sx - 2, base - 37, r / 2, c565(mix(cc, rgb(255, 255, 240), 0.3f))); }
      if (sw[3] > 0.3f) { uint16_t sn = c565(lit(rgb(246, 250, 255))); cv->drawFastHLine(sx - 10, base - 27, 6, sn); cv->drawFastHLine(sx + 5, base - 28, 6, sn); }
      break; }
    case 5: { C3 c = lit(vegSeason(rgb(110, 150, 70), sw));
      for (int k = -3; k <= 3; k += 2) cv->drawLine(sx + k, base, sx + k + (k > 0 ? 1 : -1), base - 12 - (h + k) % 6, c565(c));
      cv->fillRect(sx + 1, base - 15, 2, 4, c565(lit(rgb(120, 80, 50))));
      break; }
    case 6: { if (sw[3] > 0.7f) break;
      uint16_t fc = c565(lit((h & 2) ? rgb(255, 240, 120) : rgb(190, 140, 250)));
      for (int k = 0; k < 4; k++) { int fx = sx + (int)(hash32(k, h) % 14) - 7, fy = base - 2 - hash32(k, h + 1) % 5;
        cv->drawFastVLine(fx, fy, base - fy, c565(lit(green))); px(fx, fy - 1, fc); px(fx - 1, fy, fc); px(fx + 1, fy, fc); }
      break; }
    case 7: { // mushrooms
      C3 cap = lit(rgb(200, 60, 50)), stem = lit(rgb(236, 226, 206));
      for (int k = 0; k < 3; k++) { int mx = sx + k * 5 - 5, mh = 3 + (h >> k) % 3;
        cv->drawFastVLine(mx, base - mh, mh, c565(stem)); cv->fillCircle(mx, base - mh, 2, c565(cap)); px(mx - 1, base - mh - 1, c565(rgb(255, 240, 230))); }
      break; }
  }
}
int propKind(int biome, uint32_t h) {
  switch (biome) {
    case MEADOW: return (h % 3 == 0) ? 0 : 6;
    case PINES: return (h % 5 == 0) ? 7 : (h % 4 == 0 ? 0 : 1);
    case RUINS: return (h % 3 == 0) ? 3 : (h % 3 == 1 ? 2 : 6);
    case LAKE: return (h % 2) ? 5 : 6;
    default: return (h % 3 == 0) ? 6 : 4;
  }
}
void drawProps(const float sw[4]) {
  const float spacing = 34;
  int first = (int)floorf((S.camX - 30) / spacing), last = (int)floorf((S.camX + W + 30) / spacing);
  for (int i = first; i <= last; i++) {
    float wx = i * spacing;
    int ii = ((int)floorf(wrapLoop(wx) / spacing));
    uint32_t h = hash32(ii, 41);
    wx += h % 30;
    int sx = (int)floorf(wx - S.camX);
    Look pl = lookAt(wx);
    float pick = hashf(ii, 42); int bio = 0; float acc = 0;
    for (int k = 0; k < BIOME_COUNT; k++) { acc += pl.w[k]; if (pick <= acc) { bio = k; break; } }
    if (treeNear(wx, 24) >= 0) continue;                     // your trees get room
    drawProp(sx, propKind(bio, h), h, sw, pl);
  }
}

void drawGround(const Look& L, const float sw[4]) {
  C3 soil = lit(L.p.soil);
  for (int x = 0; x < W; x++) {
    Look here = lookAt(S.camX + x);          // the ground under each spot keeps its own color
    C3 grass = lit(vegSeason(here.p.grass, sw));
    soil = lit(mix(mix(here.p.soil, rgb(230, 236, 244), sw[3] * 0.55f), shade(here.p.soil, 0.7f), S.wet * 0.5f));
    cv->drawFastVLine(x, GROUND, H - GROUND, c565(soil));
    cv->drawFastVLine(x, GROUND - 1, 4, c565(grass));
    uint16_t blade = c565(shade(grass, 0.8f)), lite = c565(mix(grass, rgb(255, 255, 255), 0.2f)), peb = c565(shade(soil, 0.78f)), peb2 = c565(mix(soil, rgb(255, 255, 255), 0.15f));
    int wx = (int)wrapLoop(S.camX + x);
    uint32_t h = hash32(wx, 51);
    if ((h & 3) == 0) px(x, GROUND - 2, blade);
    if ((h & 7) == 1) px(x, GROUND - 3, lite);
    if ((h & 63) == 5) { int py = GROUND + 6 + (h >> 8) % 10; px(x, py, peb); px(x + 1, py, peb); px(x, py - 1, peb2); }
  }
  // puddles that fill when it rains and mirror the sky
  if (S.wet > 0.05f) {
    C3 sky = lit(mix(L.p.skyTop, L.p.skyBot, 0.5f));
    for (int i = (int)floorf(S.camX / 60) - 1; i <= (int)floorf((S.camX + W) / 60) + 1; i++) {
      int ii = (int)floorf(wrapLoop(i * 60.0f) / 60); if (hashf(ii, 52) < 0.45f) continue;
      int px0 = (int)(i * 60 + hashf(ii, 53) * 40 - S.camX), py = GROUND + 7 + hash32(ii, 54) % 8;
      int rw = (int)((5 + hash32(ii, 55) % 7) * S.wet), rh = max(1, rw / 4);
      if (rw > 1) { cv->fillRoundRect(px0 - rw, py - rh, rw * 2, rh * 2 + 1, rh, c565(mix(soil, sky, 0.7f)));
        cv->drawFastHLine(px0 - rw / 2, py - rh + 1, rw / 2, c565(mix(sky, rgb(255, 255, 255), 0.4f))); }
    }
  }
}

void drawForeground(const Look& L, const float sw[4]) {
  for (int i = 0; i < 26; i++) {
    float wx = i * 14 + hashf(i, 61) * 10;
    int x = (int)fmodf(wx - S.camX * 1.25f, 364); if (x < -10) x += 364; x -= 10;
    uint16_t c = c565(lit(shade(vegSeason(lookAt((S.camX * 1.25f + x) / 1.25f).p.grass, sw), 0.75f)));  // stays one color while it passes
    int hh = 5 + hash32(i, 62) % 6;
    cv->drawLine(x, H, x - 2, H - hh, c); cv->drawLine(x + 2, H, x + 3, H - hh - 2, c); cv->drawLine(x + 4, H, x + 6, H - hh + 1, c);
  }
  if (S.fog > 0.1f) { uint16_t fc = c565(lit(rgb(230, 236, 240)));
    for (int y = 64; y < 112; y += 2) for (int x = ((y / 2) & 3) + (int)(now / 200) % 4; x < W; x += 4) if (hashf(x * 7 + y, 81) < S.fog * 0.35f) px(x, y, fc); }
}

// ================================================================ bonsai in the ground
struct TreePt { float x, y; };
void drawBonsai(int cx, int baseY, float g, int seed, const float sw[4]) {
  // mossy mound and a ring of stones
  C3 moss = lit(vegSeason(rgb(86, 150, 66), sw)), stone = lit(rgb(150, 146, 140));
  cv->fillRoundRect(cx - 10, baseY - 4, 21, 6, 3, c565(lit(rgb(110, 82, 60))));
  cv->fillRoundRect(cx - 9, baseY - 5, 19, 3, 2, c565(moss));
  for (int k = -10; k <= 10; k += 5) { cv->fillRoundRect(cx + k - 2, baseY - 2, 4, 3, 1, c565(shade(stone, 0.9f + 0.05f * (k & 1)))); }
  if (g <= 0.001f) { px(cx, baseY - 6, c565(lit(rgb(130, 200, 90)))); px(cx + 1, baseY - 7, c565(lit(rgb(150, 220, 100)))); return; }

  int top = baseY - 4;
  C3 bark = lit(rgb(112, 80, 58)), barkLite = lit(rgb(150, 112, 80));
  float trunkG = clamp01(g / 0.55f);
  TreePt pts[8];
  for (int i = 0; i < 8; i++) { float t = i / 7.0f; pts[i] = {cx + sinf(seed * 1.7f + t * 3.4f) * 8 * t, top - t * 34.0f}; }
  int segs = (int)(trunkG * 7); float partial = trunkG * 7 - segs;
  for (int i = 0; i < 7 && i <= segs; i++) {
    TreePt a = pts[i], b = pts[i + 1];
    if (i == segs) b = {a.x + (b.x - a.x) * partial, a.y + (b.y - a.y) * partial};
    int thick = 5 - (i * 2) / 3; if (thick < 2) thick = 2;
    for (int k = 0; k < thick; k++) cv->drawLine(a.x + k - thick / 2, a.y, b.x + k - thick / 2, b.y, c565(k == 0 ? barkLite : bark));
  }
  // roots
  cv->drawLine(cx - 1, top, cx - 6, top + 2, c565(bark)); cv->drawLine(cx + 1, top, cx + 6, top + 2, c565(bark));
  struct Br { int at; int side; float len; float rise; float start; };
  Br brs[5] = {{2, (seed & 1) ? 1 : -1, 16, 3, 0.2f}, {3, (seed & 1) ? -1 : 1, 17, 5, 0.32f}, {5, (seed & 2) ? 1 : -1, 13, 4, 0.45f}, {6, (seed & 2) ? -1 : 1, 10, 3, 0.55f}, {7, 0, 0, 0, 0.5f}};
  TreePt tips[5]; float padR[5];
  for (int i = 0; i < 5; i++) {
    float bg = clamp01((g - brs[i].start) / 0.25f);
    TreePt a = pts[brs[i].at];
    tips[i] = {a.x + brs[i].side * brs[i].len * bg, a.y - brs[i].rise * bg};
    if (i < 4 && bg > 0) { cv->drawLine(a.x, a.y, tips[i].x, tips[i].y, c565(bark)); cv->drawLine(a.x, a.y + 1, tips[i].x, tips[i].y + 1, c565(bark)); }
    padR[i] = clamp01((g - brs[i].start - 0.1f) / 0.35f) * (i == 4 ? 10 : 8.5f - i * 0.7f);
  }
  C3 leaf = rgb(118 * sw[0] + 60 * sw[1] + 222 * sw[2] + 80 * sw[3], 196 * sw[0] + 150 * sw[1] + 112 * sw[2] + 90 * sw[3], 84 * sw[0] + 70 * sw[1] + 40 * sw[2] + 70 * sw[3]);
  leaf = lit(leaf);
  float bare = sw[3];
  for (int i = 0; i < 5; i++) if (padR[i] > 0.5f) {
    int r = (int)(padR[i] * (1 - bare * 0.85f));
    TreePt p = tips[i];
    if (r >= 1) {
      int rw = r + r / 2;
      uint16_t dk = c565(shade(leaf, 0.66f)), md = c565(leaf), lt = c565(mix(leaf, rgb(255, 255, 200), 0.28f));
      cv->fillRoundRect(p.x - rw, p.y - r / 2, rw * 2 + 1, r + 2, r / 2 + 1, dk);
      for (int k = -1; k <= 1; k++) cv->fillCircle(p.x + k * (rw * 2 / 3), p.y - 1 - (k == 0 ? r / 3 : 0), r * 2 / 3 + 1, md);
      for (int k = -1; k <= 1; k += 2) cv->fillCircle(p.x + k * (rw / 3), p.y - r / 2, r / 3 + 1, lt);
      for (int k = 0; k < r * 2; k++) { int lx = p.x - rw + (int)(hash32(k, i + seed * 13) % (rw * 2)); int ly = p.y - r / 2 + (int)(hash32(k + 50, i + seed * 13) % (r + 1));
        px(lx, ly, (k & 1) ? lt : dk); }
    }
    if (bare > 0.3f) cv->drawFastHLine(p.x - padR[i] * 0.8f, p.y - 1, padR[i] * 1.6f + 1, c565(lit(rgb(244, 248, 255))));
    if (g > 0.85f && r > 2) for (int k = 0; k < 4; k++) {
      int bx = p.x + (int)(hash32(k, i * 7 + seed) % (2 * r)) - r, by = p.y + (int)(hash32(k + 9, i * 7 + seed) % (2 * r)) - r - 1;
      if (sw[0] > 0.4f) { px(bx, by, c565(lit(rgb(255, 196, 220)))); px(bx + 1, by, c565(lit(rgb(255, 236, 244)))); }
      else if (sw[1] > 0.4f && k < 2) { px(bx, by, c565(lit(rgb(220, 40, 60)))); px(bx, by + 1, c565(lit(rgb(160, 20, 40)))); }
    }
  }
  if (g >= 1) {   // a bird lives here once it's fully grown
    TreePt p = tips[4];
    int bx = p.x + 2, by = p.y - padR[4] * (1 - bare * 0.85f) - 3 + ((now / 350 + seed) % 7 == 0 ? -1 : 0);
    uint16_t body = c565(lit(rgb(220, 70, 60))), wing = c565(lit(rgb(160, 40, 40)));
    cv->fillRect(bx, by, 4, 3, body); px(bx + 4, by, 0xFFE0); px(bx + 3, by, 0x0000); px(bx + 1, by + 1, wing); px(bx + 2, by + 1, wing);
    px(bx - 1, by + 1, wing); px(bx + 1, by + 3, 0x8410); px(bx + 3, by + 3, 0x8410);
  }
  if (sw[2] > 0.4f && g > 0.4f && random(100) < 3) addBit(B_LEAF, tips[random(5)].x, tips[0].y, -random(4, 14), random(10, 20), 4, random(2) ? c565(rgb(232, 128, 40)) : c565(rgb(214, 70, 40)));
}

void drawTrees(const float sw[4]) {
  float cam = wrapLoop(S.camX);
  for (int i = 0; i < MAXTREES; i++) if (S.trees[i].used) {
    float sx = S.trees[i].wx - cam;
    if (sx < -LOOP / 2) sx += LOOP; if (sx > LOOP / 2) sx -= LOOP;
    if (sx < -40 || sx > W + 40) continue;
    drawBonsai((int)sx, GROUND + 1, S.trees[i].g, S.trees[i].seed, sw);
  }
}

// ================================================================ critters
const char* const RABBIT0[] = {"......d.d.", ".....dpdpd", ".....dpdwd", "....dwwwwd", ".dddwwwwed", "dwwwwwwwwd", "twwlllwwd.", ".dwwwwwwd.", "..dd..dd.."};
const char* const RABBIT1[] = {".......d.d", "......dpdp", "......dwdw", "..dddwwwwd", ".dwwwwwwed", "twwwwlllwd", ".dwwwwwwd.", "dd.....dd.", ".........."};
const char* const FOX0[] = {"...........d.d.", "ww........doodo", "wo.......dooeod", ".oo......doooww", "..ooooooooooww.", "..oooooooooow..", "...dd.....dd...", "...d.......d...", "..............."};
const char* const FOX1[] = {"...........d.d.", "ww........doodo", "wo.......dooeod", ".oo......doooww", "..ooooooooooww.", "..oooooooooow..", "....d.....d....", "....dd.....dd..", "..............."};
const char* const DEER0[] = {"............a.a.", "...........a.a.a", "............aa..", "...........bbb..", "...........bebb.", "...........bbbbd", "..........bbbl..", "..b......bbbl...", "..bbbbbbbbbbl...", "..bwbbwbbbbbl...", "..bbbbbbbbbbb...", "..lllllllllll...", "...b.b.....b.b..", "...b.b.....b.b..", "...d.d.....d.d.."};
const char* const DEER1[] = {"............a.a.", "...........a.a.a", "............aa..", "...........bbb..", "...........bebb.", "...........bbbbd", "..........bbbl..", "..b......bbbl...", "..bbbbbbbbbbl...", "..bwbbwbbbbbl...", "..bbbbbbbbbbb...", "..lllllllllll...", "..b...b...b...b.", ".b.....b.b.....b", ".d.....d.d.....d"};
const char* const BIRD0[] = {"..w....", "..ww...", ".ccccy.", "..cc...", "......."};
const char* const BIRD1[] = {".......", ".ccccy.", "..ww...", "..w....", "......."};
const char* const BIRDP[] = {"...cc..", "..ccey.", ".wccc..", "..ccc..", "...d..."};
const char* const DUCK0[] = {".......gg.", "......ggeo", "......gg..", "bbbbbbbb..", ".bbwwwbb..", "..bbbbb..."};

void drawCritters() {
  static const C3 RB[] = {rgb(70, 56, 48), rgb(176, 150, 128), rgb(226, 214, 196), rgb(20, 20, 20), rgb(230, 150, 160), rgb(250, 250, 250)};
  static const C3 FX[] = {rgb(60, 40, 30), rgb(222, 120, 48), rgb(246, 240, 230), rgb(20, 20, 20)};
  static const C3 DR[] = {rgb(160, 108, 64), rgb(220, 190, 150), rgb(70, 48, 32), rgb(210, 190, 150), rgb(20, 20, 20), rgb(246, 236, 220)};
  static const C3 BD[] = {rgb(90, 130, 210), rgb(60, 90, 160), rgb(250, 200, 60), rgb(20, 20, 20), rgb(80, 60, 40)};
  static const C3 DK[] = {rgb(40, 130, 80), rgb(20, 20, 20), rgb(240, 150, 40), rgb(150, 110, 80), rgb(240, 236, 226)};
  for (auto& c : S.crit) if (c.active) {
    int sx = (int)(c.wx - S.camX), by = (int)c.y;
    bool flip = c.facing < 0;
    bool moving = c.state == C_FLEE || c.state == C_FOLLOW;
    int fr = moving ? ((now / 140) & 1) : ((now / 900) % 5 == 0);
    switch (c.type) {
      case RABBIT: { PixMap m = {10, 9, fr ? RABBIT1 : RABBIT0}; drawMap(m, sx, by, 2, flip, "dwlept", RB, 6); break; }
      case FOX: { PixMap m = {15, 9, fr ? FOX1 : FOX0}; drawMap(m, sx, by + 2, 2, flip, "dowe", FX, 4); break; }
      case DEER: { PixMap m = {16, 15, fr ? DEER1 : DEER0}; drawMap(m, sx, by, 2, flip, "bldaew", DR, 6); break; }
      case BIRD: { PixMap m = {7, 5, c.state == C_FLEE ? (fr ? BIRD1 : BIRD0) : BIRDP}; drawMap(m, sx, by, 2, flip, "cwyed", BD, 5); break; }
      case DUCK: { PixMap m = {10, 6, DUCK0}; drawMap(m, sx, by, 2, flip, "geobw", DK, 5); break; }
    }
  }
}

// ================================================================ finds
void drawFindIcon(int idx, int cx, int cy, int s) {   // s = size multiplier (1 = about 8 px)
  auto P = [&](int x, int y, int w, int h, C3 c) { cv->fillRect(cx + x * s, cy + y * s, w * s, h * s, c565(c)); };
  auto Cc = [&](int x, int y, int r, C3 c) { cv->fillCircle(cx + x * s, cy + y * s, r * s, c565(c)); };
  switch (idx) {
    case 0: Cc(0, 1, 3, rgb(176, 110, 50)); P(-3, -3, 7, 3, rgb(110, 76, 40)); P(0, -4, 1, 1, rgb(80, 56, 30)); break;
    case 1: Cc(-2, -1, 2, rgb(70, 170, 70)); Cc(2, -1, 2, rgb(70, 170, 70)); Cc(-2, 2, 2, rgb(70, 170, 70)); Cc(2, 2, 2, rgb(80, 190, 80)); P(0, 2, 1, 3, rgb(50, 120, 50)); break;
    case 2: P(0, 0, 1, 4, rgb(90, 150, 70)); Cc(0, -2, 3, rgb(246, 246, 240)); Cc(0, -2, 1, rgb(220, 220, 200)); break;
    case 3: for (int k = 0; k < 4; k++) P(-2 + (k & 1), -3 + k * 2, 4 - (k & 1), 2, rgb(140 - k * 10, 90, 50)); P(0, -4, 1, 1, rgb(90, 60, 30)); break;
    case 4: for (int k = -3; k <= 3; k++) { P(k, -k / 2, 1, 1, rgb(60, 110, 210)); P(k, -k / 2 + 1, 1, 1, rgb(110, 160, 240)); } P(-4, 2, 1, 1, rgb(200, 200, 200)); break;
    case 5: P(-1, 0, 2, 4, rgb(240, 232, 214)); Cc(0, -1, 3, rgb(210, 50, 40)); P(-2, -2, 1, 1, rgb(255, 255, 255)); P(1, -1, 1, 1, rgb(255, 255, 255)); break;
    case 6: Cc(0, 0, 3, rgb(230, 180, 40)); Cc(0, 0, 2, rgb(250, 210, 80)); P(0, -1, 1, 3, rgb(170, 120, 20)); break;
    case 7: Cc(0, 0, 3, rgb(140, 140, 150)); P(-1, -2, 1, 4, rgb(90, 200, 220)); P(-1, -2, 3, 1, rgb(90, 200, 220)); break;
    case 8: P(-3, -3, 7, 7, rgb(190, 110, 80)); P(-2, -2, 5, 5, rgb(220, 150, 100)); P(-1, -1, 3, 3, rgb(60, 120, 160)); break;
    case 9: Cc(0, 0, 3, rgb(240, 200, 180)); Cc(1, -1, 2, rgb(250, 220, 200)); Cc(1, -1, 1, rgb(200, 150, 130)); break;
    case 10: Cc(0, 0, 3, rgb(120, 130, 140)); Cc(-1, -1, 1, rgb(170, 180, 190)); break;
    case 11: P(-3, -1, 7, 2, rgb(170, 230, 240)); P(-2, -2, 5, 1, rgb(200, 240, 250)); P(-3, 0, 1, 1, rgb(90, 160, 180)); break;
    case 12: Cc(-2, 2, 2, rgb(210, 30, 50)); Cc(2, 2, 2, rgb(210, 30, 50)); P(-1, -3, 1, 4, rgb(90, 140, 60)); P(1, -3, 1, 4, rgb(90, 140, 60)); break;
    case 13: Cc(-1, -1, 2, rgb(250, 150, 190)); Cc(1, -1, 2, rgb(250, 150, 190)); P(-2, 0, 5, 2, rgb(250, 150, 190)); P(0, 2, 1, 1, rgb(250, 150, 190)); break;
    case 14: for (int k = 0; k < 5; k++) { float a = k * 1.2566f; Cc((int)(cosf(a) * 2), (int)(sinf(a) * 2), 1, rgb(255, 190, 214)); } Cc(0, 0, 1, rgb(250, 220, 90)); break;
  }
}

void drawFindOnPath() {
  if (!S.findOut) return;
  int sx = (int)(S.findWx - S.camX);
  if (sx < -10 || sx > W + 10) return;
  if ((now / 200) % 3 != 0) { px(sx - 3, GROUND - 6, 0xFFE0); px(sx + 3, GROUND - 9, 0xFFFF); }
  drawFindIcon(S.findIdx, sx, GROUND - 3, 1);
}

// ================================================================ the Gremlet
void drawGremlet() {
  const Species& s = sp();
  int idx = s.tags[S.anim][0] + S.frame;
  const uint8_t* f = s.px + idx * FRAME_W * FRAME_H;
  int left = GX - FRAME_W * SCALE / 2, top = GROUND + 1 - FRAME_H * SCALE;
  if (S.walking) top -= ((now / 120) % 2);
  stipple(GX - 18, GROUND, 36, 2, c565(lit(rgb(60, 50, 40))));
  bool tint = S.night > 0.05f || S.cloudy > 0.05f || DL.golden > 0.05f;
  for (int yy = 0; yy < FRAME_H; yy++)
    for (int xx = 0; xx < FRAME_W; xx++) {
      uint8_t ci = pgm_read_byte(&f[yy * FRAME_W + (S.facing < 0 ? FRAME_W - 1 - xx : xx)]);
      if (ci == 0) continue;
      uint16_t c = pgm_read_word(&s.pal[ci]);
      if (tint) c = c565(lit(from565(c), 0.5f));
      cv->fillRect(left + xx * SCALE, top + yy * SCALE, SCALE, SCALE, c);
    }
}

void drawBits() {
  for (auto& b : S.bits) if (b.life > 0) {
    int x = (int)b.x, y = (int)b.y;
    switch (b.kind) {
      case B_PETAL: px(x, y, b.col); px(x + 1, y, b.col); break;
      case B_LEAF: px(x, y, b.col); px(x + 1, y + (sinf(b.ph) > 0), b.col); break;
      case B_SNOW: px(x, y, 0xFFFF); if (((int)b.ph) & 1) px(x + 1, y, 0xDEFB); break;
      case B_FIREFLY: if (sinf(b.ph * 2) > -0.2f) { px(x, y, 0xFFE8); stipple(x - 1, y - 1, 3, 3, 0x8C40); } break;
      case B_SPARK: px(x, y, b.col); px(x - 1, y, b.col); px(x + 1, y, b.col); px(x, y - 1, b.col); px(x, y + 1, b.col); break;
      case B_GROW: px(x, y, b.col); px(x + 1, y - 1, 0xBFF0); break;
      case B_HEART: cv->fillCircle(x - 2, y, 2, b.col); cv->fillCircle(x + 2, y, 2, b.col); cv->fillTriangle(x - 4, y + 1, x + 4, y + 1, x, y + 5, b.col); break;
      case B_ZZZ: cv->setTextColor(0xBDF7); cv->setTextSize(1); cv->setCursor(x, y); cv->print("z"); break;
      case B_RAIN: cv->drawLine(x, y, x - 1, y - 4, c565(lit(rgb(170, 200, 230), 0.4f))); break;
      case B_SPLASH: px(x - 1, y - 1, 0xBE9F); px(x + 1, y - 1, 0xBE9F); break;
      case B_RIPPLE: { int r = (int)((0.5f - b.life) * 10) + 1; cv->drawFastHLine(x - r, y, 2, 0xBE9F); cv->drawFastHLine(x + r - 1, y, 2, 0xBE9F); break; }
      case B_ITEM: drawFindIcon(b.col, x, y, 1); break;
    }
  }
}

// ================================================================ HUD and journal
void textShadow(int x, int y, const char* t, uint16_t col, int size = 1) {
  cv->setTextSize(size);
  cv->setTextColor(0x0000); cv->setCursor(x + 1, y + 1); cv->print(t);
  cv->setTextColor(col); cv->setCursor(x, y); cv->print(t);
  cv->setTextSize(1);
}

void drawHud(int batteryPct) {
  textShadow(4, 3, sp().name, 0xFFFF);
  for (int i = 0; i < 5; i++) {
    bool on = S.fullness > i * 0.2f + 0.05f;
    int bx = 6 + i * 8, by = 16;
    cv->fillCircle(bx, by, 2, on ? 0xD8A7 : 0x4208); px(bx, by - 3, on ? 0x2C64 : 0x4208);
  }
  float sw[4]; seasonW(S.season, sw);
  int si = 0; for (int i = 1; i < 4; i++) if (sw[i] > sw[si]) si = i;
  int ix = 52, iy = 16;
  if (si == 0) { cv->fillCircle(ix, iy, 2, 0xFD9C); px(ix, iy, 0xFFE0); }
  else if (si == 1) cv->fillCircle(ix, iy, 2, 0xFFE0);
  else if (si == 2) cv->fillTriangle(ix - 2, iy + 2, ix + 2, iy + 2, ix, iy - 3, 0xEB00);
  else { px(ix, iy, 0xFFFF); px(ix - 2, iy, 0xFFFF); px(ix + 2, iy, 0xFFFF); px(ix, iy - 2, 0xFFFF); px(ix, iy + 2, 0xFFFF); }
  // clock (when Wi-Fi knows the time) and battery
  char b[12];
  if (S.timeOK) { int hh = (int)S.hour, mm = (int)((S.hour - hh) * 60); int h12 = hh % 12 == 0 ? 12 : hh % 12;
    snprintf(b, sizeof b, "%d:%02d", h12, mm); textShadow(W - 6 * strlen(b) - 4, 3, b, 0xFFFF); }
  if (batteryPct >= 0) { snprintf(b, sizeof b, "%d%%", batteryPct); textShadow(W - 6 * strlen(b) - 4, S.timeOK ? 13 : 3, b, S.timeOK ? 0xC618 : 0xFFFF); }
  if (now < S.labelUntil) {
    int tw = strlen(S.label) * (strlen(S.label) > 18 ? 6 : 12);
    textShadow((W - tw) / 2, 32, S.label, 0xFFFF, strlen(S.label) > 18 ? 1 : 2);
  }
  if (S.fullness < 0.2f && S.mode == FREE && (now / 600) % 2) textShadow(64, 13, "hungry", 0xF800);
}

void drawJournal() {
  C3 paper = rgb(236, 222, 190), ink = rgb(70, 50, 36), line = rgb(196, 174, 136);
  cv->fillRect(0, 0, W, H, c565(rgb(40, 30, 24)));
  cv->fillRoundRect(4, 3, W - 8, H - 6, 6, c565(paper));
  cv->drawRoundRect(6, 5, W - 12, H - 10, 5, c565(line));
  cv->setTextSize(1); cv->setTextColor(c565(ink)); cv->setCursor(14, 10); cv->print("Journal");
  int total = 0, kinds = 0; for (int i = 0; i < FIND_COUNT; i++) { total += S.found[i]; kinds += S.found[i] > 0; }
  char b[40]; snprintf(b, sizeof b, "%d/15 found", kinds); cv->setCursor(W - 14 - 6 * strlen(b), 10); cv->print(b);
  for (int i = 0; i < FIND_COUNT; i++) {
    int col = i % 5, row = i / 5;
    int x = 18 + col * 42, y = 22 + row * 26;
    bool sel = i == S.journalSel;
    cv->fillRoundRect(x, y, 36, 22, 4, c565(sel ? rgb(250, 238, 206) : mix(paper, line, 0.35f)));
    if (sel) cv->drawRoundRect(x, y, 36, 22, 4, c565(rgb(200, 120, 60)));
    if (S.found[i]) { drawFindIcon(i, x + 14, y + 11, 2); if (S.found[i] > 1) { snprintf(b, sizeof b, "%d", S.found[i]); cv->setTextColor(c565(ink)); cv->setCursor(x + 36 - 6 * strlen(b) - 2, y + 13); cv->print(b); } }
    else { cv->setTextColor(c565(line)); cv->setCursor(x + 15, y + 7); cv->print("?"); }
  }
  const FindDef& f = FINDS[S.journalSel];
  cv->setTextColor(c565(ink));
  cv->setCursor(14, 97);
  if (S.found[S.journalSel]) { cv->print(f.name); cv->setCursor(14, 107); snprintf(b, sizeof b, "Found in %s", BIOME_NAMES[f.biome]); cv->print(b); }
  else { cv->print("Not found yet"); cv->setCursor(14, 107); snprintf(b, sizeof b, "Look in %s", BIOME_NAMES[f.biome]); cv->print(b); }
  cv->setTextColor(c565(mix(ink, paper, 0.4f)));
  cv->setCursor(14, 118);
  snprintf(b, sizeof b, "Trees: %d  Wi-Fi: %s", treesPlanted(), S.wifiOK ? "on" : (S.wifiSetup ? "setup" : "off"));
  cv->print(b);
}

void draw(GFXcanvas16& canvas, int batteryPct) {
  cv = &canvas;
  if (S.mode == JOURNAL) { drawJournal(); return; }
  DL = daylight();
  float sw[4]; seasonW(S.season, sw);
  Look L = lookAt(S.camX + GX);
  drawSky(L, sw);
  drawFar(L, sw);
  drawMid(L, sw);
  drawTreeline(L, sw);
  drawLake(L, sw);
  drawProps(sw);
  drawGround(L, sw);
  drawTrees(sw);
  drawFindOnPath();
  drawCritters();
  if (S.berry) { cv->fillCircle(S.berryX, S.berryY, 3, 0xD8A7); px(S.berryX, S.berryY - 4, 0x2C64); }
  drawGremlet();
  drawBits();
  drawForeground(L, sw);
  drawHud(batteryPct);
}

}  // namespace G
