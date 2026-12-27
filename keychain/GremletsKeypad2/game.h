// Gremlets Keypad: the world, the Gremlet, the bonsai and the seasons.
// Everything that's drawn or decided lives here; GremletsKeypad2.ino only reads the buttons and knob.
#pragma once
#include <Adafruit_GFX.h>
#include <math.h>
#include "sprites.h"

namespace G {

const int W = 240, H = 135;
const int GROUND = 117;          // where feet touch
const int SCALE = 2;             // Gremlet drawn 2x (64 px tall)
const int GX = 162;              // Gremlet's spot on screen (it walks right, the world scrolls)
const int CART_X = 100;          // bonsai cart center

// ---------------------------------------------------------------- colors
struct C3 { float r, g, b; };
inline C3 rgb(int r, int g, int b) { return {(float)r, (float)g, (float)b}; }
inline C3 mix(C3 a, C3 b, float t) { return {a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t}; }
inline C3 shade(C3 a, float k) { return {a.r * k, a.g * k, a.b * k}; }
inline uint16_t c565(C3 c) {
  int r = c.r < 0 ? 0 : c.r > 255 ? 255 : (int)c.r, g = c.g < 0 ? 0 : c.g > 255 ? 255 : (int)c.g, b = c.b < 0 ? 0 : c.b > 255 ? 255 : (int)c.b;
  return ((r & 0xF8) << 8) | ((g & 0xFC) << 3) | (b >> 3);
}
inline float clamp01(float v) { return v < 0 ? 0 : v > 1 ? 1 : v; }

// ---------------------------------------------------------------- noise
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

// ---------------------------------------------------------------- biomes
enum Biome { MEADOW, PINES, RUINS, LAKE, CHERRY, BIOME_COUNT };
const char* BIOME_NAMES[] = {"Meadow", "Misty Pines", "Old Ruins", "Lakeside", "Cherry Grove"};
struct Pal { C3 skyTop, skyBot, far, mid, grass, soil; };
const Pal PALS[BIOME_COUNT] = {
  {rgb(92, 170, 236), rgb(206, 236, 246), rgb(140, 176, 206), rgb(104, 176, 92), rgb(96, 184, 72), rgb(150, 112, 74)},
  {rgb(78, 128, 162), rgb(196, 222, 222), rgb(104, 138, 150), rgb(44, 104, 84), rgb(70, 140, 70), rgb(112, 92, 70)},
  {rgb(132, 122, 196), rgb(248, 204, 176), rgb(150, 126, 166), rgb(108, 124, 92), rgb(98, 150, 74), rgb(140, 120, 100)},
  {rgb(70, 168, 226), rgb(222, 244, 246), rgb(118, 168, 196), rgb(86, 156, 112), rgb(92, 170, 84), rgb(168, 140, 96)},
  {rgb(140, 176, 232), rgb(252, 216, 228), rgb(170, 166, 214), rgb(120, 176, 110), rgb(108, 178, 82), rgb(156, 118, 92)},
};
const float BIOME_LEN = 1100;

struct Look { float w[BIOME_COUNT]; Pal p; };

// ---------------------------------------------------------------- state
struct Bit { float x, y, vx, vy, life, ph; uint8_t kind; uint16_t col; };
enum BitKind { B_PETAL, B_LEAF, B_SNOW, B_FIREFLY, B_SPARK, B_HEART, B_ZZZ, B_GROW };
const int MAXBITS = 48;

enum Mode { FREE, TEND, SEASON, EAT, PET, PLAY, SLEEPY, SLEEP, WAKE, CHEER };

struct State {
  int species = 0;
  float camX = 0;                 // how far we've walked
  bool walking = false;
  uint32_t walkUntil = 0, restUntil = 0;
  Anim anim = A_IDLE; int frame = 0; uint32_t frameStart = 0; bool loopAnim = true;
  int facing = 1;
  Mode mode = FREE; uint32_t modeUntil = 0;
  float growth[9] = {0};          // each Gremlet's own bonsai, 0 to 1
  float season = 0;               // 0 spring, 1 summer, 2 autumn, 3 winter (wraps)
  float night = 0, nightGoal = 0;
  float fullness = 0.7f;
  uint32_t lastInput = 0;
  bool berry = false; float berryX = 0, berryY = 0, berryVy = 0;
  bool birdHere = false; float birdY = -30;
  uint32_t labelUntil = 0; char label[24] = "";
  Bit bits[MAXBITS];
  float wheel = 0;
} S;

uint32_t now = 0;

const Species& sp() { return SPECIES[S.species]; }

void play(Anim a, bool loop = true) {
  if (S.anim != a) { S.anim = a; S.frame = 0; S.frameStart = now; }
  S.loopAnim = loop;
}
void setMode(Mode m, uint32_t ms = 0) { S.mode = m; S.modeUntil = ms ? now + ms : 0; }
void showLabel(const char* t, uint32_t ms = 1600) { strncpy(S.label, t, 23); S.label[23] = 0; S.labelUntil = now + ms; }

void addBit(uint8_t kind, float x, float y, float vx, float vy, float life, uint16_t col) {
  for (auto& b : S.bits) if (b.life <= 0) { b = {x, y, vx, vy, life, (float)(random(628)) / 100.0f, kind, col}; return; }
}

const char* seasonName(float s) {
  static const char* N[] = {"Spring", "Summer", "Autumn", "Winter"};
  int i = ((int)floorf(s + 0.5f)) % 4; if (i < 0) i += 4; return N[i];
}

// season weights: how much of spring/summer/autumn/winter we're in right now
void seasonW(float s, float w[4]) {
  float t = fmodf(s, 4.0f); if (t < 0) t += 4;
  int a = (int)t; float f = t - a; f = f * f * (3 - 2 * f);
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
  float pos = worldX / BIOME_LEN;
  int i = (int)floorf(pos); float f = pos - i;
  int a = ((i % BIOME_COUNT) + BIOME_COUNT) % BIOME_COUNT, b = (a + 1) % BIOME_COUNT;
  float t = f < 0.72f ? 0 : (f - 0.72f) / 0.28f; t = t * t * (3 - 2 * t);
  for (int k = 0; k < BIOME_COUNT; k++) L.w[k] = 0;
  L.w[a] += 1 - t; L.w[b] += t;
  const Pal &A = PALS[a], &B = PALS[b];
  L.p = {mix(A.skyTop, B.skyTop, t), mix(A.skyBot, B.skyBot, t), mix(A.far, B.far, t), mix(A.mid, B.mid, t), mix(A.grass, B.grass, t), mix(A.soil, B.soil, t)};
  return L;
}
int biomeAt(float worldX) { int i = (int)floorf(worldX / BIOME_LEN); return ((i % BIOME_COUNT) + BIOME_COUNT) % BIOME_COUNT; }

// ---------------------------------------------------------------- input (called by the .ino)
void wake() {
  S.lastInput = now;
  if (S.mode == SLEEP || S.mode == SLEEPY) { setMode(WAKE, 900); play(A_WAKE, false); S.nightGoal = 0; }
}

void growTurn(int detents) {        // knob clockwise
  wake();
  if (S.mode == WAKE) return;
  float& g = S.growth[S.species];
  float before = g;
  g = clamp01(g + 0.03f * detents);
  S.walking = false; S.facing = -1;
  setMode(TEND, 1300); play(A_PET);
  for (int k = 0; k < 3; k++) addBit(B_GROW, CART_X + random(-14, 15), GROUND - 22 - g * 46 + random(-6, 6), random(-10, 11), -random(10, 30), 1.0f, 0x7FE8);
  if (before < 1 && g >= 1) { setMode(CHEER, 2600); play(A_DANCE); S.facing = 1; showLabel("Fully grown!", 2200); S.birdHere = true; S.birdY = -20;
    for (int k = 0; k < 14; k++) addBit(B_SPARK, CART_X + random(-30, 31), GROUND - 70 + random(-20, 20), random(-20, 21), -random(10, 40), 1.4f, 0xFFE0); }
}

void seasonTurn(int detents) {      // knob counterclockwise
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
  wake();
  if (S.berry || S.mode == SLEEP) return;
  S.berry = true; S.berryX = CART_X + 6; S.berryY = GROUND - 20 - S.growth[S.species] * 40; S.berryVy = -40;
  S.walking = false;
}

void pet() {
  wake(); if (S.mode == WAKE || S.mode == SLEEP) return;
  setMode(PET, 1600); play(A_PET); S.walking = false; S.facing = 1;
  for (int k = 0; k < 4; k++) addBit(B_HEART, GX + random(-14, 15), GROUND - 56, random(-8, 9), -random(14, 26), 1.3f, 0xF96D);
}

void dance() {
  wake(); if (S.mode == WAKE || S.mode == SLEEP) return;
  setMode(PLAY, 2400); play(A_DANCE); S.walking = false; S.facing = 1;
  for (int k = 0; k < 8; k++) addBit(B_SPARK, GX + random(-24, 25), GROUND - 40 + random(-20, 10), random(-16, 17), -random(10, 30), 1.1f, 0xFFE0);
  S.fullness = fmaxf(0, S.fullness - 0.02f);
}

void nextGremlet() {
  wake();
  for (int k = 0; k < 16; k++) addBit(B_LEAF, GX + random(-20, 21), GROUND - 30 + random(-20, 15), random(-30, 31), -random(10, 40), 1.0f, c565(rgb(120, 200, 90)));
  S.species = (S.species + 1) % SPECIES_COUNT;
  setMode(FREE); play(A_WAVE, false); S.walking = false; S.restUntil = now + 1500;
  S.birdHere = S.growth[S.species] >= 1; S.birdY = 0;
  showLabel(sp().name, 1400);
}

// ---------------------------------------------------------------- update
void update(float dt) {
  // modes ending
  if (S.modeUntil && now > S.modeUntil) {
    if (S.mode == SLEEPY) { setMode(SLEEP); play(A_SLEEP); }
    else { setMode(FREE); play(A_IDLE); S.facing = 1; S.restUntil = now + 800; }
  }

  // walking along by itself
  if (S.mode == FREE && !S.berry) {
    if (S.walking && now > S.walkUntil) { S.walking = false; S.restUntil = now + 1800 + random(3500); play(random(3) ? A_IDLE : A_LOOK); }
    else if (!S.walking && now > S.restUntil) { S.walking = true; S.walkUntil = now + 4000 + random(7000); S.facing = 1; play(A_WALK); }
    if (S.walking) { S.camX += 24 * dt; S.wheel += 24 * dt; }
    else if (S.anim != A_IDLE && S.anim != A_LOOK && S.anim != A_WAVE) play(A_IDLE);
    if (S.anim == A_WAVE && S.frame >= sp().tags[A_WAVE][1] - sp().tags[A_WAVE][0]) play(A_IDLE);
  }

  // berry pops off the bonsai and the Gremlet eats it
  if (S.berry) {
    S.berryVy += 260 * dt; S.berryY += S.berryVy * dt; S.berryX += 40 * dt;
    if (S.berryX > GX - 14) S.berryX = GX - 14;
    if (S.berryY >= GROUND - 6) {
      S.berry = false; setMode(EAT, 1500); play(A_REACT); S.facing = -1;
      S.fullness = fminf(1, S.fullness + 0.25f);
      for (int k = 0; k < 3; k++) addBit(B_HEART, GX, GROUND - 56, random(-8, 9), -random(14, 26), 1.2f, 0xF96D);
    }
  }

  // sleepy after a minute alone
  if (S.mode == FREE && !S.berry && now - S.lastInput > 60000) { S.walking = false; setMode(SLEEPY, 2400); play(A_YAWN, false); S.nightGoal = 1; }
  S.night += (S.nightGoal - S.night) * fminf(1, dt * 0.8f);
  if (S.mode == SLEEP && random(1000) < 1.0f * dt * 1000) addBit(B_ZZZ, GX + 12, GROUND - 60, 5, -9, 2.6f, 0);

  // hunger: full to empty in about 8 hours
  S.fullness = fmaxf(0, S.fullness - dt / (8 * 3600.0f));

  // the bird that lives in a fully grown bonsai
  if (S.growth[S.species] >= 1) { S.birdHere = true; S.birdY += (0 - S.birdY) * fminf(1, dt * 2); }

  // seasonal weather
  float sw[4]; seasonW(S.season, sw);
  int bio = biomeAt(S.camX + GX);
  float petals = sw[0] * 1.5f + (bio == CHERRY ? sw[0] * 4 + sw[1] * 1 : 0);
  if (random(1000) < petals * dt * 1000) addBit(B_PETAL, random(W + 40), -4, -random(8, 20), random(10, 22), 8, c565(rgb(255, 190, 214)));
  if (random(1000) < sw[2] * 3 * dt * 1000) addBit(B_LEAF, random(W + 40), -4, -random(10, 26), random(14, 26), 8, random(2) ? c565(rgb(232, 128, 40)) : c565(rgb(214, 70, 40)));
  if (random(1000) < sw[3] * 9 * dt * 1000) addBit(B_SNOW, random(W + 20), -3, -random(2, 8), random(10, 20), 10, 0xFFFF);
  if (S.night > 0.5f && random(1000) < 1.5f * dt * 1000) addBit(B_FIREFLY, random(W), 60 + random(50), 0, 0, 6, 0xFFE8);

  float scroll = S.walking ? 24 : 0;
  for (auto& b : S.bits) if (b.life > 0) {
    b.life -= dt; b.ph += dt * 3;
    switch (b.kind) {
      case B_PETAL: case B_LEAF: b.x += (b.vx + sinf(b.ph) * 12 - scroll) * dt; b.y += b.vy * dt; if (b.y > GROUND + 10) b.life = 0; break;
      case B_SNOW: b.x += (b.vx + sinf(b.ph) * 5 - scroll) * dt; b.y += b.vy * dt; if (b.y > H) b.life = 0; break;
      case B_FIREFLY: b.x += sinf(b.ph * 0.7f) * 8 * dt; b.y += cosf(b.ph * 0.5f) * 6 * dt; break;
      default: b.x += b.vx * dt; b.y += b.vy * dt; b.vy *= 0.98f; break;
    }
  }

  // animation frames
  const Species& s = sp();
  int from = s.tags[S.anim][0], to = s.tags[S.anim][1];
  uint16_t dur = pgm_read_word(&s.dur[from + S.frame]);
  if (now - S.frameStart >= dur) { S.frameStart = now; if (from + S.frame < to) S.frame++; else if (S.loopAnim) S.frame = 0; }
}

// ---------------------------------------------------------------- drawing helpers
GFXcanvas16* cv;
inline void px(int x, int y, uint16_t c) { if (x >= 0 && x < W && y >= 0 && y < H) cv->drawPixel(x, y, c); }
inline void stipple(int x, int y, int w, int h, uint16_t c, int phase = 0) {
  for (int yy = y; yy < y + h; yy++) for (int xx = x + ((yy + phase) & 1); xx < x + w; xx += 2) px(xx, yy, c);
}

C3 nightify(C3 c, float n, float amount = 0.75f) { return mix(c, mix(shade(c, 0.25f), rgb(18, 24, 60), 0.5f), n * amount); }

// ---------------------------------------------------------------- the world
void drawSky(const Look& L, const float sw[4]) {
  C3 top = L.p.skyTop, bot = L.p.skyBot;
  top = mix(top, rgb(176, 188, 206), sw[3] * 0.45f); bot = mix(bot, rgb(226, 232, 240), sw[3] * 0.5f);
  bot = mix(bot, rgb(252, 196, 150), sw[2] * 0.35f);
  top = nightify(top, S.night, 0.9f); bot = nightify(bot, S.night, 0.85f);
  for (int y = 0; y < GROUND; y += 3) cv->fillRect(0, y, W, 3, c565(mix(top, bot, (float)y / GROUND)));
  // sun or moon
  C3 sun = mix(rgb(255, 244, 200), rgb(236, 240, 255), S.night);
  int sx = 200, sy = 22;
  cv->fillCircle(sx, sy, 9, c565(mix(bot, sun, 0.35f)));
  cv->fillCircle(sx, sy, 7, c565(sun));
  if (S.night > 0.5f) cv->fillCircle(sx + 3, sy - 2, 6, c565(mix(top, bot, 0.15f)));
  // stars
  if (S.night > 0.2f) for (int i = 0; i < 40; i++) {
    int x = hash32(i, 7) % W, y = hash32(i, 8) % 70;
    if ((hash32(i + now / 400, 9) & 7) != 0) px(x, y, c565(mix(top, rgb(255, 255, 230), S.night)));
  }
  // clouds drifting slowly
  C3 cloud = nightify(mix(rgb(255, 255, 255), bot, 0.2f), S.night, 0.8f);
  for (int i = 0; i < 4; i++) {
    float cx = fmodf(hashf(i, 3) * 400 - S.camX * 0.08f - now / 900.0f, 320) ; if (cx < -40) cx += 320;
    int cy = 18 + hash32(i, 4) % 30;
    for (int k = 0; k < 4; k++) cv->fillCircle(cx + k * 9 - 13, cy + (k % 2 ? -3 : 0), 6 + (k % 2) * 2, c565(cloud));
  }
}

void drawFar(const Look& L, const float sw[4]) {
  C3 c = nightify(mix(L.p.far, L.p.skyBot, 0.15f), S.night);
  uint16_t col = c565(c), snow = c565(nightify(rgb(240, 246, 252), S.night)), rim = c565(mix(c, rgb(255, 255, 255), 0.15f));
  float snowAmt = 0.25f + sw[3] * 0.6f;
  for (int x = 0; x < W; x++) {
    float wx = S.camX * 0.12f + x;
    float n = vnoise(wx / 38.0f, 11) * 0.65f + vnoise(wx / 13.0f, 12) * 0.35f;
    int top = 40 + (int)((1 - n) * 34);
    cv->drawFastVLine(x, top, GROUND - top, col);
    int cap = (int)((60 - top) * snowAmt); if (cap > 0) cv->drawFastVLine(x, top, cap, snow); else px(x, top, rim);
  }
}

void drawMid(const Look& L, const float sw[4]) {
  C3 base = vegSeason(L.p.mid, sw);
  C3 c = nightify(mix(base, L.p.far, 0.25f), S.night);
  uint16_t col = c565(c), dark = c565(shade(c, 0.82f));
  for (int x = 0; x < W; x++) {
    float wx = S.camX * 0.4f + x;
    float n = vnoise(wx / 46.0f, 21);
    int top = 74 + (int)((1 - n) * 22);
    // pine silhouettes in the forest
    float pw = L.w[PINES];
    if (pw > 0.05f) {
      int k = (int)floorf(wx / 9.0f); float f = wx / 9.0f - k;
      float h = (14 + hashf(k, 22) * 18) * pw;
      int tip = top - (int)(h * (1 - fabsf(f - 0.5f) * 2));
      if (tip < top) cv->drawFastVLine(x, tip, top - tip, dark);
    }
    cv->drawFastVLine(x, top, GROUND - top, col);
  }
  // mist band in the forest and by the lake
  float mist = L.w[PINES] * 0.9f + L.w[LAKE] * 0.4f;
  if (mist > 0.1f) stipple(0, 88, W, (int)(10 * mist), c565(nightify(mix(L.p.skyBot, rgb(255, 255, 255), 0.4f), S.night)), now / 300);
}

void drawTreeline(const Look& L, const float sw[4]) {
  C3 base = vegSeason(mix(L.p.mid, L.p.grass, 0.4f), sw);
  float bloom = L.w[CHERRY] * (sw[0] + sw[1] * 0.2f);
  base = mix(base, rgb(246, 168, 200), bloom * 0.85f);
  C3 c = nightify(mix(base, L.p.far, 0.12f), S.night);
  uint16_t dk = c565(shade(c, 0.85f)), md = c565(c), lt = c565(mix(c, rgb(255, 255, 220), 0.15f));
  float spacing = 13;
  float off = S.camX * 0.68f;
  int first = (int)floorf((off - 20) / spacing), last = (int)floorf((off + W + 20) / spacing);
  for (int i = first; i <= last; i++) {
    float wx = i * spacing;
    int sx = (int)(wx - off);
    float wL = 1 - L.w[LAKE] * 0.9f;
    if (hashf(i, 71) > wL) continue;
    int r = 6 + hash32(i, 72) % 6, by = 100 + hash32(i, 73) % 5;
    if (L.w[PINES] > 0.5f && (i & 1)) { cv->fillTriangle(sx - r, by + 4, sx + r, by + 4, sx, by - r * 2, dk); continue; }
    cv->fillCircle(sx, by, r, dk); cv->fillCircle(sx - 2, by - 2, r - 2, md); px(sx - 3, by - r + 1, lt); px(sx - 4, by - r + 2, lt);
    if (sw[3] > 0.4f) cv->drawFastHLine(sx - r + 2, by - r + 1, r, c565(nightify(rgb(244, 248, 255), S.night)));
  }
  cv->fillRect(0, 104, W, GROUND - 104, dk);
}

void drawLake(const Look& L, const float sw[4]) {
  float w = L.w[LAKE]; if (w < 0.05f) return;
  int top = GROUND - 2 - (int)(16 * w);
  C3 water = mix(rgb(70, 150, 200), rgb(200, 220, 236), sw[3] * 0.7f);
  water = nightify(mix(water, L.p.skyTop, 0.3f), S.night);
  cv->fillRect(0, top, W, GROUND - top, c565(water));
  uint16_t glint = c565(mix(water, rgb(255, 255, 255), 0.5f));
  for (int i = 0; i < 14; i++) {
    int gx = (int)(hash32(i, 31) % W + now / 60 + S.camX * 0.6f) % W, gy = top + 2 + hash32(i, 32) % max(1, GROUND - top - 3);
    cv->drawFastHLine(gx, gy, 3 + hash32(i, 33) % 4, glint);
  }
}

// props standing in the world: pines, pillars, lanterns, blossom trees, bushes, flowers, reeds
void drawProp(int sx, int kind, uint32_t h, const Look& L, const float sw[4]) {
  int base = GROUND - 1;
  C3 green = vegSeason(L.p.grass, sw);
  switch (kind) {
    case 0: { // bush with flowers
      C3 c = nightify(shade(green, 0.85f), S.night);
      cv->fillCircle(sx, base - 5, 6, c565(c)); cv->fillCircle(sx + 6, base - 4, 5, c565(c)); cv->fillCircle(sx - 6, base - 3, 4, c565(shade(c, 0.9f)));
      if (sw[3] < 0.6f) { uint16_t fc = (h & 1) ? c565(nightify(rgb(255, 220, 90), S.night)) : c565(nightify(rgb(240, 120, 170), S.night));
        px(sx - 3, base - 8, fc); px(sx + 4, base - 7, fc); px(sx + 1, base - 10, fc); }
      else { cv->drawFastHLine(sx - 6, base - 10, 13, c565(nightify(rgb(246, 250, 255), S.night))); }
      break; }
    case 1: { // pine
      int hgt = 34 + h % 20; C3 c = nightify(mix(rgb(34, 96, 70), green, 0.25f), S.night);
      cv->fillRect(sx - 1, base - 6, 3, 6, c565(nightify(rgb(96, 64, 40), S.night)));
      for (int t = 0; t < 3; t++) { int ty = base - 6 - t * (hgt / 4), hw = 12 - t * 3;
        cv->fillTriangle(sx - hw, ty, sx + hw, ty, sx, ty - hgt / 2, c565(shade(c, 1.0f - t * 0.06f)));
        if (sw[3] > 0.3f) cv->drawLine(sx - hw / 2, ty - hgt / 4, sx, ty - hgt / 2, c565(nightify(rgb(244, 248, 255), S.night))); }
      break; }
    case 2: { // stone pillar with moss
      int hgt = 26 + h % 22; C3 st = nightify(rgb(156, 150, 140), S.night);
      cv->fillRect(sx - 5, base - hgt, 10, hgt, c565(st));
      cv->drawFastVLine(sx + 4, base - hgt, hgt, c565(shade(st, 0.8f)));
      cv->drawLine(sx - 2, base - hgt + 8, sx + 1, base - hgt + 14, c565(shade(st, 0.7f)));
      cv->fillRect(sx - 6, base - hgt - 3, 12, 4, c565(nightify(vegSeason(rgb(90, 160, 70), sw), S.night)));
      break; }
    case 3: { // stone lantern, glows at night
      C3 st = nightify(rgb(150, 146, 136), S.night);
      cv->fillRect(sx - 2, base - 10, 4, 10, c565(st));
      cv->fillRect(sx - 4, base - 16, 8, 6, c565(st));
      cv->fillTriangle(sx - 7, base - 16, sx + 7, base - 16, sx, base - 22, c565(shade(st, 0.85f)));
      C3 glow = mix(rgb(90, 80, 60), rgb(255, 214, 110), 0.3f + S.night * 0.7f);
      cv->fillRect(sx - 2, base - 15, 4, 4, c565(glow));
      if (S.night > 0.3f) stipple(sx - 9, base - 22, 18, 16, c565(mix(rgb(40, 40, 60), rgb(255, 214, 110), S.night * 0.5f)), (h >> 3) & 1);
      break; }
    case 4: { // blossom tree
      C3 bark = nightify(rgb(110, 74, 56), S.night);
      cv->fillRect(sx - 2, base - 22, 4, 22, c565(bark));
      cv->drawLine(sx, base - 16, sx - 8, base - 26, c565(bark)); cv->drawLine(sx, base - 18, sx + 9, base - 27, c565(bark));
      C3 bloom = rgb(250, 168, 200);
      C3 c = rgb(bloom.r * sw[0] + 96 * sw[1] + 226 * sw[2] + 0 * sw[3], bloom.g * sw[0] + 176 * sw[1] + 110 * sw[2], bloom.b * sw[0] + 86 * sw[1] + 50 * sw[2]);
      float leafy = 1 - sw[3];
      if (leafy > 0.15f) { C3 cc = nightify(c, S.night); int r = 8 * leafy + 2;
        cv->fillCircle(sx - 7, base - 28, r, c565(shade(cc, 0.9f))); cv->fillCircle(sx + 8, base - 29, r, c565(shade(cc, 0.95f))); cv->fillCircle(sx, base - 34, r + 1, c565(cc)); }
      if (sw[3] > 0.3f) { uint16_t sn = c565(nightify(rgb(246, 250, 255), S.night)); cv->drawFastHLine(sx - 10, base - 27, 6, sn); cv->drawFastHLine(sx + 5, base - 28, 6, sn); }
      break; }
    case 5: { // reeds
      C3 c = nightify(vegSeason(rgb(110, 150, 70), sw), S.night);
      for (int k = -3; k <= 3; k += 2) { cv->drawLine(sx + k, base, sx + k + (k > 0 ? 1 : -1), base - 12 - (h + k) % 6, c565(c)); }
      cv->fillRect(sx + 1, base - 15, 2, 4, c565(nightify(rgb(120, 80, 50), S.night)));
      break; }
    case 6: { // flowers
      if (sw[3] > 0.7f) break;
      uint16_t fc = c565(nightify((h & 2) ? rgb(255, 240, 120) : rgb(190, 140, 250), S.night));
      for (int k = 0; k < 4; k++) { int fx = sx + (int)(hash32(k, h) % 14) - 7, fy = base - 2 - hash32(k, h + 1) % 5;
        cv->drawFastVLine(fx, fy, base - fy, c565(nightify(green, S.night))); px(fx, fy - 1, fc); px(fx - 1, fy, fc); px(fx + 1, fy, fc); }
      break; }
  }
}

int propKind(int biome, uint32_t h) {
  switch (biome) {
    case MEADOW: return (h % 3 == 0) ? 0 : 6;
    case PINES: return (h % 4 == 0) ? 0 : 1;
    case RUINS: return (h % 3 == 0) ? 3 : (h % 3 == 1 ? 2 : 6);
    case LAKE: return (h % 2) ? 5 : 6;
    default: return (h % 3 == 0) ? 6 : 4;
  }
}

void drawProps(const Look& L, const float sw[4]) {
  const float spacing = 34;
  int first = (int)floorf((S.camX - 30) / spacing), last = (int)floorf((S.camX + W + 30) / spacing);
  for (int i = first; i <= last; i++) {
    uint32_t h = hash32(i, 41);
    float wx = i * spacing + (h % 30);
    int sx = (int)(wx - S.camX);
    Look pl = lookAt(wx);
    // in a blend zone, pick the biome by chance so they mingle
    float pick = hashf(i, 42); int bio = 0; float acc = 0;
    for (int k = 0; k < BIOME_COUNT; k++) { acc += pl.w[k]; if (pick <= acc) { bio = k; break; } }
    if (sx > GX - 60 && sx < GX + 26 && (h % 2)) continue;   // keep the Gremlet's spot clear-ish
    drawProp(sx, propKind(bio, h), h, pl, sw);
  }
}

void drawGround(const Look& L, const float sw[4]) {
  C3 grass = nightify(vegSeason(L.p.grass, sw), S.night);
  C3 soil = nightify(mix(L.p.soil, rgb(230, 236, 244), sw[3] * 0.55f), S.night);
  cv->fillRect(0, GROUND, W, H - GROUND, c565(soil));
  cv->fillRect(0, GROUND - 1, W, 4, c565(grass));
  uint16_t blade = c565(shade(grass, 0.8f)), lite = c565(mix(grass, rgb(255, 255, 255), 0.2f)), peb = c565(shade(soil, 0.78f)), peb2 = c565(mix(soil, rgb(255, 255, 255), 0.15f));
  for (int x = 0; x < W; x++) {
    int wx = (int)(S.camX + x);
    uint32_t h = hash32(wx, 51);
    if ((h & 3) == 0) px(x, GROUND - 2, blade);
    if ((h & 7) == 1) px(x, GROUND - 3, lite);
    if ((h & 63) == 5) { int py = GROUND + 6 + (h >> 8) % 10; px(x, py, peb); px(x + 1, py, peb); px(x, py - 1, peb2); }
  }
  // path stones
  for (int x = 0; x < W; x++) { int wx = (int)(S.camX + x); if (wx % 23 == 0) cv->fillRect(x, GROUND + 4, 6, 2, peb); }
}

void drawForeground(const Look& L, const float sw[4]) {
  C3 grass = nightify(shade(vegSeason(L.p.grass, sw), 0.75f), S.night);
  uint16_t c = c565(grass);
  for (int i = 0; i < 26; i++) {
    float wx = i * 14 + hashf(i, 61) * 10;
    int x = (int)fmodf(wx - S.camX * 1.25f, 364); if (x < -10) x += 364; x -= 10;
    int hh = 5 + hash32(i, 62) % 6;
    cv->drawLine(x, H, x - 2, H - hh, c); cv->drawLine(x + 2, H, x + 3, H - hh - 2, c); cv->drawLine(x + 4, H, x + 6, H - hh + 1, c);
  }
}

// ---------------------------------------------------------------- the bonsai on its cart
struct TreePt { float x, y; };

void drawBonsai(int cx, int baseY, float g, int seed, const float sw[4]) {
  // pot
  static const C3 POTS[9] = {rgb(70, 120, 176), rgb(60, 130, 200), rgb(120, 112, 104), rgb(176, 96, 70), rgb(176, 110, 60), rgb(150, 90, 120), rgb(186, 98, 62), rgb(96, 120, 140), rgb(140, 70, 70)};
  C3 pot = nightify(POTS[seed % 9], S.night);
  cv->fillRect(cx - 9, baseY - 7, 18, 7, c565(pot));
  cv->fillRect(cx - 10, baseY - 9, 20, 3, c565(mix(pot, rgb(255, 255, 255), 0.18f)));
  cv->drawFastHLine(cx - 7, baseY - 3, 14, c565(shade(pot, 0.75f)));
  cv->fillRect(cx - 8, baseY - 10, 16, 2, c565(nightify(rgb(96, 70, 50), S.night)));
  for (int k = -7; k <= 7; k += 2) px(cx + k, baseY - 11, c565(nightify(vegSeason(rgb(90, 160, 70), sw), S.night)));
  if (g <= 0.001f) { px(cx, baseY - 11, c565(nightify(rgb(130, 200, 90), S.night))); return; }

  int top = baseY - 10;
  C3 bark = nightify(rgb(112, 80, 58), S.night), barkLite = nightify(rgb(150, 112, 80), S.night);
  // trunk: a curvy path up, revealed as it grows
  float trunkG = clamp01(g / 0.55f);
  TreePt pts[8];
  for (int i = 0; i < 8; i++) {
    float t = i / 7.0f;
    pts[i] = {cx + sinf(seed * 1.7f + t * 3.4f) * 8 * t, top - t * 34.0f};
  }
  int segs = (int)(trunkG * 7);
  float partial = trunkG * 7 - segs;
  for (int i = 0; i < 7 && i <= segs; i++) {
    TreePt a = pts[i], b = pts[i + 1];
    if (i == segs) { b = {a.x + (b.x - a.x) * partial, a.y + (b.y - a.y) * partial}; }
    int thick = 5 - (i * 2) / 3; if (thick < 2) thick = 2;
    for (int k = 0; k < thick; k++) cv->drawLine(a.x + k - thick / 2, a.y, b.x + k - thick / 2, b.y, c565(k == 0 ? barkLite : bark));
  }
  // branches and leaf pads
  struct Br { int at; int side; float len; float rise; float start; };
  Br brs[5] = {{2, (seed & 1) ? 1 : -1, 16, 3, 0.2f}, {3, (seed & 1) ? -1 : 1, 17, 5, 0.32f}, {5, (seed & 2) ? 1 : -1, 13, 4, 0.45f}, {6, (seed & 2) ? -1 : 1, 10, 3, 0.55f}, {7, 0, 0, 0, 0.5f}};
  TreePt tips[5]; float padR[5];
  for (int i = 0; i < 5; i++) {
    float bg = clamp01((g - brs[i].start) / 0.25f);
    TreePt a = pts[brs[i].at];
    tips[i] = {a.x + brs[i].side * brs[i].len * bg, a.y - brs[i].rise * bg};
    if (i < 4 && bg > 0) { cv->drawLine(a.x, a.y, tips[i].x, tips[i].y, c565(bark)); cv->drawLine(a.x, a.y + 1, tips[i].x, tips[i].y + 1, c565(bark)); }
    float pg = clamp01((g - brs[i].start - 0.1f) / 0.35f);
    padR[i] = pg * (i == 4 ? 10 : 8.5f - i * 0.7f);
  }
  // foliage color by season: spring fresh green, summer deep green, autumn fire, winter bare with snow
  C3 leaf = rgb(118 * sw[0] + 60 * sw[1] + 222 * sw[2] + 80 * sw[3], 196 * sw[0] + 150 * sw[1] + 112 * sw[2] + 90 * sw[3], 84 * sw[0] + 70 * sw[1] + 40 * sw[2] + 70 * sw[3]);
  leaf = nightify(leaf, S.night);
  float bare = sw[3];
  for (int i = 0; i < 5; i++) if (padR[i] > 0.5f) {
    int r = (int)(padR[i] * (1 - bare * 0.85f));
    TreePt p = tips[i];
    if (r >= 1) {
      // a cloud shaped pad: wide and flat like a real bonsai, dark underneath, sunlit on top
      int rw = r + r / 2;
      uint16_t dk = c565(shade(leaf, 0.66f)), md = c565(leaf), lt = c565(mix(leaf, rgb(255, 255, 200), 0.28f));
      cv->fillRoundRect(p.x - rw, p.y - r / 2, rw * 2 + 1, r + 2, r / 2 + 1, dk);
      for (int k = -1; k <= 1; k++) cv->fillCircle(p.x + k * (rw * 2 / 3), p.y - 1 - (k == 0 ? r / 3 : 0), r * 2 / 3 + 1, md);
      for (int k = -1; k <= 1; k += 2) cv->fillCircle(p.x + k * (rw / 3), p.y - r / 2, r / 3 + 1, lt);
      for (int k = 0; k < r * 2; k++) { int lx = p.x - rw + (int)(hash32(k, i + seed * 13) % (rw * 2)); int ly = p.y - r / 2 + (int)(hash32(k + 50, i + seed * 13) % (r + 1));
        px(lx, ly, (k & 1) ? lt : dk); }
    }
    if (bare > 0.3f) cv->drawFastHLine(p.x - padR[i] * 0.8f, p.y - 1, padR[i] * 1.6f + 1, c565(nightify(rgb(244, 248, 255), S.night)));
    // blossoms in spring, fruit in summer, once grown
    if (g > 0.85f && r > 2) {
      for (int k = 0; k < 4; k++) {
        int bx = p.x + (int)(hash32(k, i * 7 + seed) % (2 * r)) - r, by = p.y + (int)(hash32(k + 9, i * 7 + seed) % (2 * r)) - r - 1;
        if (sw[0] > 0.4f) { px(bx, by, c565(nightify(rgb(255, 196, 220), S.night))); px(bx + 1, by, c565(nightify(rgb(255, 236, 244), S.night))); }
        else if (sw[1] > 0.4f && k < 2) { px(bx, by, c565(nightify(rgb(220, 40, 60), S.night))); px(bx, by + 1, c565(nightify(rgb(160, 20, 40), S.night))); }
      }
    }
  }
  // a little bird lives here once it's fully grown
  if (S.birdHere && g >= 1) {
    TreePt p = tips[4];
    int bx = p.x + 2, by = p.y - padR[4] * (1 - bare * 0.85f) - 3 + (int)S.birdY + ((now / 350) % 6 == 0 ? -1 : 0);
    uint16_t body = c565(nightify(rgb(220, 70, 60), S.night)), wing = c565(nightify(rgb(160, 40, 40), S.night));
    cv->fillRect(bx, by, 4, 3, body); px(bx + 4, by, 0xFFE0); px(bx + 3, by, 0x0000); px(bx + 1, by + 1, wing); px(bx + 2, by + 1, wing);
    px(bx - 1, by + 1, wing); px(bx + 1, by + 3, 0x8410); px(bx + 3, by + 3, 0x8410);
  }
  // autumn leaves drifting off the tree
  if (sw[2] > 0.4f && g > 0.4f && random(100) < 4) addBit(B_LEAF, tips[random(5)].x, tips[0].y, -random(4, 14), random(10, 20), 4, random(2) ? c565(rgb(232, 128, 40)) : c565(rgb(214, 70, 40)));
}

void drawCart(const float sw[4]) {
  int cx = CART_X, y = GROUND - 9;
  C3 wood = nightify(rgb(140, 96, 60), S.night), dark = nightify(rgb(92, 60, 38), S.night);
  // rope to the Gremlet
  if (S.mode != TEND) cv->drawLine(cx + 18, y + 1, GX - 14, GROUND - 22, c565(nightify(rgb(200, 180, 140), S.night)));
  cv->fillRect(cx - 17, y, 34, 4, c565(wood));
  cv->drawFastHLine(cx - 17, y + 3, 34, c565(dark));
  for (int w = -1; w <= 1; w += 2) {
    int wx = cx + w * 11, wy = GROUND - 4;
    cv->fillCircle(wx, wy, 5, c565(dark)); cv->fillCircle(wx, wy, 3, c565(wood)); px(wx, wy, c565(dark));
    float a = S.wheel / 5.0f;
    cv->drawLine(wx, wy, wx + cosf(a) * 4, wy + sinf(a) * 4, c565(dark));
  }
  drawBonsai(cx, y, S.growth[S.species], S.species * 3 + 5, sw);
}

void drawGremlet() {
  const Species& s = sp();
  int idx = s.tags[S.anim][0] + S.frame;
  const uint16_t* f = s.px + idx * FRAME_W * FRAME_H;
  int left = GX - FRAME_W * SCALE / 2, top = GROUND + 1 - FRAME_H * SCALE;
  if (S.walking) top -= ((now / 120) % 2);
  // soft shadow
  stipple(GX - 18, GROUND, 36, 2, c565(nightify(rgb(60, 50, 40), S.night)));
  for (int yy = 0; yy < FRAME_H; yy++)
    for (int xx = 0; xx < FRAME_W; xx++) {
      uint16_t c = pgm_read_word(&f[yy * FRAME_W + (S.facing < 0 ? FRAME_W - 1 - xx : xx)]);
      if (c == TRANSPARENT) continue;
      if (S.night > 0.05f) {
        C3 cc = rgb(((c >> 11) & 31) << 3, ((c >> 5) & 63) << 2, (c & 31) << 3);
        c = c565(nightify(cc, S.night, 0.55f));
      }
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
    }
  }
}

void textShadow(int x, int y, const char* t, uint16_t col) {
  cv->setTextSize(1);
  cv->setTextColor(0x0000); cv->setCursor(x + 1, y + 1); cv->print(t);
  cv->setTextColor(col); cv->setCursor(x, y); cv->print(t);
}

void drawHud(int batteryPct) {
  textShadow(4, 3, sp().name, 0xFFFF);
  // hunger: five berries
  for (int i = 0; i < 5; i++) {
    bool on = S.fullness > i * 0.2f + 0.05f;
    int bx = 6 + i * 8, by = 16;
    cv->fillCircle(bx, by, 2, on ? 0xD8A7 : 0x4208);
    px(bx, by - 3, on ? 0x2C64 : 0x4208);
  }
  // season icon
  float sw[4]; seasonW(S.season, sw);
  int si = 0; for (int i = 1; i < 4; i++) if (sw[i] > sw[si]) si = i;
  int ix = 52, iy = 16;
  if (si == 0) { cv->fillCircle(ix, iy, 2, 0xFD9C); px(ix, iy, 0xFFE0); }
  else if (si == 1) { cv->fillCircle(ix, iy, 2, 0xFFE0); }
  else if (si == 2) { cv->fillTriangle(ix - 2, iy + 2, ix + 2, iy + 2, ix, iy - 3, 0xEB00); }
  else { px(ix, iy, 0xFFFF); px(ix - 2, iy, 0xFFFF); px(ix + 2, iy, 0xFFFF); px(ix, iy - 2, 0xFFFF); px(ix, iy + 2, 0xFFFF); }
  if (batteryPct >= 0) { char b[8]; snprintf(b, sizeof b, "%d%%", batteryPct); textShadow(W - 6 * strlen(b) - 4, 3, b, 0xFFFF); }
  if (now < S.labelUntil) {
    int tw = strlen(S.label) * 12;
    cv->setTextSize(2);
    cv->setTextColor(0x0000); cv->setCursor((W - tw) / 2 + 1, 34 + 1); cv->print(S.label);
    cv->setTextColor(0xFFFF); cv->setCursor((W - tw) / 2, 34); cv->print(S.label);
    cv->setTextSize(1);
  }
  if (S.fullness < 0.2f && S.mode == FREE && (now / 600) % 2) textShadow(66, 13, "hungry", 0xF800);
}

void draw(GFXcanvas16& canvas, int batteryPct) {
  cv = &canvas;
  float sw[4]; seasonW(S.season, sw);
  Look L = lookAt(S.camX + GX);
  drawSky(L, sw);
  drawFar(L, sw);
  drawMid(L, sw);
  drawTreeline(L, sw);
  drawLake(L, sw);
  drawProps(L, sw);
  drawGround(L, sw);
  drawCart(sw);
  if (S.berry) { cv->fillCircle(S.berryX, S.berryY, 3, 0xD8A7); px(S.berryX, S.berryY - 4, 0x2C64); }
  drawGremlet();
  drawBits();
  drawForeground(L, sw);
  drawHud(batteryPct);
}

}  // namespace G
