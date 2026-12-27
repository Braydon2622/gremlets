Gremlets for Windows
====================

Little pixel creatures that live on your desktop. They walk along the top of the taskbar, hop onto
your windows, ride along when you drag one, nap when you step away and keep a strip of grass and
flowers growing along the bottom of the screen.

Running it
----------
1. Unzip this folder anywhere (for example Documents\Gremlets).
2. Double-click Gremlets.exe (on a Windows on ARM PC, use Gremlets-arm64.exe).
3. Three Gremlets drop in. Gremlets lives in the system tray (by the clock): click the little
   Gremlet icon for the menu. If you don't see it, look under the ^ arrow.

The exe isn't signed, so Windows SmartScreen may say "Windows protected your PC".
Click "More info", then "Run anyway". It only needs to be done once.

Things to try
-------------
- Drag a Gremlet with the mouse and drop it (or toss it).
- Rub the pointer back and forth over one to pet it.
- Right-click a Gremlet to send it home.
- Ctrl+Alt+G hides or shows them from anywhere (handy before sharing your screen).
- Tray menu: Add a Gremlet (by family), Send One Home, AI Stats and iPhone, Pause, Hide / Show,
  Start with Windows, Quit.

AI stats on your iPhone
-----------------------
Gremlets counts what the AI tools on this PC did: Claude Code, Codex and local models (Ollama).
Tokens, prompts, words, how long you were on it and how long the AI worked. See today's figures
under AI Stats and iPhone in the tray menu.

To see them on your iPhone next to your Mac's (Gremlets iPhone app, Stats tab):
1. Get your Gremlets code onto this PC. On the iPhone: Stats → Computers → Add a Computer
   (copy it or send it to yourself). Or on the Mac: Gremlets menu → iPhone → Show Widget Code.
2. Copy the code on the PC (it looks like abcd1234efgh-xxxxxxxxxxxxxxxxxxxxxxxxxx).
3. Tray menu → AI Stats and iPhone → Connect iPhone (Paste Code).

What they notice
----------------
Only which app is in front (by its program name) and how long since you last touched the keyboard
or mouse. Never what you type and never what's on screen. If you use Claude Code, one Gremlet sits
down to work beside you while it runs and throws a little dance party when it's done; it only checks
the modified times of files under %USERPROFILE%\.claude\projects.

The AI stats read those logs (and Codex's and Ollama's) on this PC to count them; the words you
wrote are counted, never kept. Until you connect an iPhone, nothing is sent anywhere. Once you do,
about every 20 minutes the numbers (plus this PC's name, CPU, memory, battery and uptime) go to
ntfy.sh, a free public relay, sealed with a key that only lives in your code. Disconnect iPhone in
the tray menu stops it.

Start with Windows
------------------
Tick "Start with Windows" in the tray menu. Untick it to stop. (It adds or removes a "Gremlets" entry
under HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Run.) Move the exe first if you
want it somewhere else, then tick it again.

Settings and removal
--------------------
Who's out and your choices are kept in %APPDATA%\Gremlets\settings.json (a log is next to it);
the AI counts in ai-usage.json beside it.
To uninstall: untick Start with Windows, quit from the tray, delete the folder and %APPDATA%\Gremlets.

Requires Windows 10 or 11.
