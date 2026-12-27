// Gremlets Keypad 3: the 9 version 2 Gremlets on a forest walk.
// Board: Adafruit ESP32-S3 Reverse TFT Feather. Knob: Adafruit I2C STEMMA QT Rotary Encoder.
//
//   Turn the knob clockwise ........ your Gremlet plants a bonsai in the ground and grows it
//                                    (the forest loops, so you'll pass your trees again)
//   Turn the knob counterclockwise . the seasons turn: spring, summer, autumn, winter
//   Press the knob ................. a berry falls and your Gremlet eats it
//   D0 (left) ...................... pet
//   D1 (middle) .................... dance
//   D2 (right) tap ................. next Gremlet
//   D2 (right) hold ................ open the journal of things you've found (knob scrolls, any button closes)
//   Hold D0 and D2 for 3 seconds ... set up Wi-Fi again
//
// Wi-Fi (optional) brings the real time of day, sunrise and sunset, and real weather (rain, fog, snow, storms).
// First time: join the Wi-Fi network "Gremlets Setup" on your phone and open http://192.168.4.1
//
// Libraries: Adafruit ST7735 and ST7789, Adafruit GFX, Adafruit seesaw, Adafruit MAX1704X.
// Board: Tools > Board > esp32 > Adafruit Feather ESP32-S3 Reverse TFT.

#include <Adafruit_GFX.h>
#include <Adafruit_ST7789.h>
#include <Adafruit_seesaw.h>
#include <Adafruit_MAX1704X.h>
#include <Preferences.h>
#include <WiFi.h>
#include <WebServer.h>
#include <HTTPClient.h>
#include <WiFiClientSecure.h>
#include <time.h>
#include "game.h"

// Where the weather comes from (Utica, Michigan). Change these to move it.
const float LATITUDE = 42.63f, LONGITUDE = -83.03f;
const char* TIMEZONE = "EST5EDT,M3.2.0,M11.1.0";   // US Eastern

Adafruit_ST7789 tft(TFT_CS, TFT_DC, TFT_RST);
GFXcanvas16 canvas(240, 135);
Adafruit_seesaw knob;
Adafruit_MAX17048 battery;
Preferences prefs;
WebServer setupServer(80);

const int KNOB_BUTTON = 24;
bool haveKnob = false, haveBattery = false, screenOn = true;
int32_t lastKnobPos = 0;
bool knobWas = false;
uint32_t lastSave = 0, lastBattRead = 0;
int battPct = -1;
String wifiName, wifiPass;
bool setupMode = false;

// what the Wi-Fi task found out (read by the game every frame)
volatile bool netTimeOK = false, netWifiOK = false;
volatile int netWeather = -1;
volatile float netSunrise = 7, netSunset = 17.5f;

struct Btn { int pin; bool activeLow; bool was; uint32_t downAt; bool held; };
Btn btns[3] = {{0, true, false, 0, false}, {1, false, false, 0, false}, {2, false, false, 0, false}};

void screenWake() { if (!screenOn) { digitalWrite(TFT_BACKLITE, HIGH); screenOn = true; } }

// ---------------------------------------------------------------- Wi-Fi setup page
const char SETUP_PAGE[] PROGMEM = R"HTML(<!doctype html><html><head><meta name=viewport content="width=device-width,initial-scale=1">
<title>Gremlets Wi-Fi</title><style>body{font-family:-apple-system,sans-serif;background:#1d3557;color:#f1f5f9;padding:24px;max-width:420px}
h1{font-size:24px}label{display:block;margin:16px 0 6px}input{width:100%;font-size:18px;padding:10px;border-radius:8px;border:0}
button{margin-top:20px;font-size:18px;padding:12px 18px;border:0;border-radius:10px;background:#7bd389;color:#10241a}</style></head>
<body><h1>Gremlets Wi-Fi</h1><p>Lets your Gremlet know the real time and weather.</p>
<form method=POST action=/save><label>Wi-Fi name</label><input name=s autocapitalize=off autocorrect=off>
<label>Wi-Fi password</label><input name=p type=password><button>Save and restart</button></form></body></html>)HTML";

void startSetup() {
  setupMode = true;
  WiFi.mode(WIFI_AP);
  WiFi.softAP("Gremlets Setup");
  setupServer.on("/", [] { setupServer.send_P(200, "text/html", SETUP_PAGE); });
  setupServer.on("/save", HTTP_POST, [] {
    prefs.putString("ssid", setupServer.arg("s"));
    prefs.putString("pass", setupServer.arg("p"));
    setupServer.send(200, "text/html", "<body style='font-family:sans-serif;padding:24px'><h2>Saved!</h2>Your Gremlet is restarting.</body>");
    delay(800);
    ESP.restart();
  });
  setupServer.begin();
  G::S.wifiSetup = true;
}

// ---------------------------------------------------------------- Wi-Fi task: time and weather, off the main loop
float parseClock(const String& body, const char* key) {   // finds "key":["2026-11-19T07:32" and returns 7.53
  int i = body.indexOf(key); if (i < 0) return -1;
  int t = body.indexOf('T', i); if (t < 0) return -1;
  int hh = body.substring(t + 1, t + 3).toInt(), mm = body.substring(t + 4, t + 6).toInt();
  return hh + mm / 60.0f;
}

void fetchWeather() {
  WiFiClientSecure client; client.setInsecure();
  HTTPClient http;
  char url[300];
  snprintf(url, sizeof url, "https://api.open-meteo.com/v1/forecast?latitude=%.2f&longitude=%.2f&current=weather_code&daily=sunrise,sunset&timezone=auto&forecast_days=1", LATITUDE, LONGITUDE);
  if (!http.begin(client, url)) return;
  if (http.GET() == 200) {
    String body = http.getString();
    int c = body.indexOf("\"current\"");
    int w = body.indexOf("\"weather_code\":", c);
    if (c >= 0 && w >= 0) netWeather = body.substring(w + 15).toInt();
    float sr = parseClock(body, "\"sunrise\":"), ss = parseClock(body, "\"sunset\":");
    if (sr > 0) netSunrise = sr; if (ss > 0) netSunset = ss;
  }
  http.end();
}

void netTask(void*) {
  uint32_t lastWeather = 0;
  bool timeStarted = false;
  for (;;) {
    if (WiFi.status() != WL_CONNECTED) {
      netWifiOK = false;
      WiFi.mode(WIFI_STA);
      WiFi.begin(wifiName.c_str(), wifiPass.c_str());
      for (int i = 0; i < 30 && WiFi.status() != WL_CONNECTED; i++) vTaskDelay(pdMS_TO_TICKS(500));
      if (WiFi.status() != WL_CONNECTED) { vTaskDelay(pdMS_TO_TICKS(60000)); continue; }
    }
    netWifiOK = true;
    if (!timeStarted) { configTzTime(TIMEZONE, "pool.ntp.org", "time.nist.gov"); timeStarted = true; }
    struct tm t; if (getLocalTime(&t, 100) && t.tm_year > 120) netTimeOK = true;
    if (lastWeather == 0 || millis() - lastWeather > 30UL * 60 * 1000) { fetchWeather(); lastWeather = millis(); }
    vTaskDelay(pdMS_TO_TICKS(5000));
  }
}

// ---------------------------------------------------------------- input
void readInputs() {
  uint32_t t = millis();
  for (int i = 0; i < 3; i++) {
    Btn& b = btns[i];
    bool down = digitalRead(b.pin) == (b.activeLow ? LOW : HIGH);
    if (down && !b.was) { b.downAt = t; b.held = false; }
    // D2 held: journal (but not while D0 is also down, that's the Wi-Fi reset combo)
    if (i == 2 && down && !b.held && t - b.downAt > 600 && !btns[0].was) { b.held = true; screenWake(); if (G::S.mode == G::JOURNAL) G::setMode(G::FREE); else G::openJournal(); }
    if (!down && b.was && !b.held && t - b.downAt > 30) {
      screenWake();
      if (i == 0) G::pet(); else if (i == 1) G::dance(); else G::nextGremlet();
    }
    b.was = down;
  }
  // hold D0 + D2 for 3 seconds: forget Wi-Fi and open setup
  if (btns[0].was && btns[2].was && t - max(btns[0].downAt, btns[2].downAt) > 3000) {
    prefs.remove("ssid"); prefs.remove("pass");
    tft.fillScreen(0); tft.setTextColor(0xFFFF); tft.setCursor(20, 60); tft.setTextSize(2); tft.print("Wi-Fi reset...");
    delay(800); ESP.restart();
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
  prefs.putFloat("camx", G::wrapLoop(G::S.camX));
  prefs.putBytes("trees", G::S.trees, sizeof(G::S.trees));
  prefs.putBytes("found", G::S.found, sizeof(G::S.found));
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

  prefs.begin("gremlets3", false);
  G::S.species = constrain(prefs.getInt("species", 6), 0, SPECIES_COUNT - 1);
  G::S.season = prefs.getFloat("season", 0.0f);
  G::S.fullness = prefs.getFloat("full", 0.7f);
  G::S.camX = prefs.getFloat("camx", 0.0f);
  memset(G::S.trees, 0, sizeof(G::S.trees));
  prefs.getBytes("trees", G::S.trees, sizeof(G::S.trees));
  prefs.getBytes("found", G::S.found, sizeof(G::S.found));
  for (auto& b : G::S.bits) b.life = 0;
  for (auto& c : G::S.crit) c.active = false;

  wifiName = prefs.getString("ssid", ""); wifiPass = prefs.getString("pass", "");
  if (wifiName.length()) xTaskCreatePinnedToCore(netTask, "net", 8192, nullptr, 1, nullptr, 0);
  else startSetup();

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

  if (setupMode) setupServer.handleClient();

  // real world
  G::S.wifiOK = netWifiOK;
  G::S.weather = netWeather;
  G::S.sunrise = netSunrise; G::S.sunset = netSunset;
  if (netTimeOK) { struct tm tmv; if (getLocalTime(&tmv, 0)) { G::S.timeOK = true; G::S.hour = tmv.tm_hour + tmv.tm_min / 60.0f + tmv.tm_sec / 3600.0f; } }

  readInputs();
  G::update(dt);

  if (haveBattery && t - lastBattRead > 5000) { lastBattRead = t; battPct = constrain((int)battery.cellPercent(), 0, 100); }

  if (G::S.mode == G::SLEEP && screenOn && t - G::S.lastInput > 240000) { digitalWrite(TFT_BACKLITE, LOW); screenOn = false; }
  if (screenOn) {
    G::draw(canvas, haveBattery ? battPct : -1);
    if (setupMode && G::S.mode != G::JOURNAL && t < 120000 && (t / 4000) % 2 == 0) {
      canvas.fillRoundRect(20, 100, 200, 30, 6, 0x0000);
      canvas.setTextSize(1); canvas.setTextColor(0xFFFF);
      canvas.setCursor(28, 104); canvas.print("Wi-Fi: join \"Gremlets Setup\"");
      canvas.setCursor(28, 116); canvas.print("then open 192.168.4.1");
    }
    tft.drawRGBBitmap(0, 0, canvas.getBuffer(), 240, 135);
  }
  if (t - lastSave > 30000) { lastSave = t; save(); }
  delay(screenOn ? 1 : 50);
}
