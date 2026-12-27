package win

import (
	"fmt"
	"image"
	"log"
	"math"
	"math/rand"
	"os"
	"path/filepath"
	"runtime"
	"sort"
	"strconv"
	"strings"
	"sync/atomic"
	"time"
	"unsafe"

	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/registry"

	"gremlets/assets"
	"gremlets/internal/aistats"
	"gremlets/internal/app"
	"gremlets/internal/render"
	"gremlets/internal/sim"
	"gremlets/internal/sprite"
)

const hiddenClass = "Gremlets.Hidden"

var familyNames = map[string]string{
	"animal": "Animals", "insect": "Bugs", "dragon": "Dragons", "mythic": "Mythical Beasts",
	"spirit": "Nature Spirits", "guardian": "Guardians",
}

type App struct {
	inst           uintptr
	hidden         uintptr // message window: tray, hotkey, display changes
	tray           tray
	overlays       []*overlay
	world          *sim.World
	species        []*sprite.Species
	byID           map[string]*sprite.Species
	names          map[int]string // creature ID → species ID
	settings       app.Settings
	settingsP      string
	quit           bool
	taskbarCreated uintptr

	monitorsKey string
	fullscreen  []bool
	claudeOn    atomic.Bool
	claudeRoot  string
	lastWindows time.Time
	lastSlow    time.Time
	lastClaude  time.Time
	lastTop     time.Time
	lastMon     time.Time
	lastStep    time.Time
	needRebuild bool
	idle        float64

	// AI stats for the iPhone.
	feed  *aistats.Feed
	phone atomic.Pointer[aistats.Pairing]
	stop  chan struct{}
}

var theApp *App

// Run starts Gremlets and returns when it quits.
func Run() error {
	runtime.LockOSThread()
	cfg, _ := os.UserConfigDir()
	dir := filepath.Join(cfg, "Gremlets")
	os.MkdirAll(dir, 0o755)
	if f, err := os.OpenFile(filepath.Join(dir, "gremlets.log"), os.O_CREATE|os.O_WRONLY|os.O_TRUNC, 0o644); err == nil {
		log.SetOutput(f)
		defer f.Close()
	}
	defer func() {
		if r := recover(); r != nil {
			log.Printf("crash: %v", r)
			msgBox(fmt.Sprintf("Gremlets hit a problem and has to close:\n%v", r))
		}
	}()

	// One at a time.
	mutex, err := windows.CreateMutex(nil, false, u16(`Local\Gremlets.SingleInstance`))
	if err == windows.ERROR_ALREADY_EXISTS {
		msgBox("Gremlets is already running. Look for the little Gremlet in the tray (near the clock).")
		return nil
	}
	if mutex != 0 {
		defer windows.CloseHandle(mutex)
	}

	if pSetProcessDpiAwarenessContext.Find() == nil {
		pSetProcessDpiAwarenessContext.Call(^uintptr(3)) // DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 = -4
	}

	all, err := sprite.LoadAll(assets.Species())
	if err != nil {
		return err
	}
	a := &App{species: all, byID: map[string]*sprite.Species{}, names: map[int]string{}, settingsP: filepath.Join(dir, "settings.json")}
	theApp = a
	for _, s := range all {
		a.byID[s.ID] = s
	}
	if home, err := os.UserHomeDir(); err == nil {
		a.claudeRoot = filepath.Join(home, ".claude", "projects")
	}
	a.settings = app.LoadSettings(a.settingsP)
	if !a.settings.FirstRunDone {
		ids := make([]string, len(all))
		for i, s := range all {
			ids[i] = s.ID
		}
		a.settings.Out = app.FirstRun(ids, 3, rand.New(rand.NewSource(time.Now().UnixNano())))
		a.settings.FirstRunDone = true
		a.save()
	}
	a.startAIStats(dir)
	defer close(a.stop)

	a.inst, _, _ = pGetModuleHandleW.Call(0)
	proc := windows.NewCallback(wndProc)
	for _, cls := range []string{overlayClass, hiddenClass} {
		wc := wndClassEx{WndProc: proc, Instance: a.inst, ClassName: u16(cls)}
		wc.Size = uint32(unsafe.Sizeof(wc))
		wc.Cursor, _, _ = pLoadCursorW.Call(0, idcArrow)
		if r, _, err := pRegisterClassExW.Call(uintptr(unsafe.Pointer(&wc))); r == 0 {
			return fmt.Errorf("RegisterClassEx %s: %v", cls, err)
		}
	}
	a.hidden, _, err = pCreateWindowExW.Call(wsExToolWindow, uintptr(unsafe.Pointer(u16(hiddenClass))), uintptr(unsafe.Pointer(u16("Gremlets"))),
		wsPopup, 0, 0, 0, 0, 0, 0, a.inst, 0)
	if a.hidden == 0 {
		return fmt.Errorf("CreateWindowEx: %v", err)
	}
	a.taskbarCreated, _, _ = pRegisterWindowMessageW.Call(uintptr(unsafe.Pointer(u16("TaskbarCreated"))))
	if r, _, _ := pRegisterHotKey.Call(a.hidden, 1, modControl|modAlt|modNoRepeat, 'G'); r == 0 {
		log.Printf("Ctrl+Alt+G is taken by another app")
	}

	mons := monitors()
	u := 1.0
	if len(mons) > 0 {
		u = mons[0].scale
	}
	a.world = sim.New(u, time.Now().UnixNano())
	a.rebuildMonitors(mons)
	for _, id := range a.settings.Out {
		if sp := a.byID[id]; sp != nil {
			a.names[a.world.Add(sp, nil).ID] = id
		}
	}

	iconSize, _, _ := pGetSystemMetrics.Call(smCxSmIcon)
	if iconSize < 16 {
		iconSize = 16
	}
	a.tray = tray{hwnd: a.hidden, icon: makeIcon(render.Icon(a.trayFrame(), int(iconSize)))}
	a.tray.add()
	defer a.tray.remove()

	log.Printf("started: %d species, %d monitors, scale %.2f", len(all), len(mons), u)
	a.loop()
	for _, o := range a.overlays {
		o.destroy()
	}
	pUnregisterHotKey.Call(a.hidden, 1)
	a.save()
	return nil
}

func (a *App) trayFrame() *image.NRGBA {
	sp := a.byID["mossfawn"]
	if sp == nil {
		sp = a.species[0]
	}
	return sp.Sheet.Frames[sp.Sheet.Tags["idle"].From]
}

func msgBox(text string) {
	pMessageBoxW.Call(0, uintptr(unsafe.Pointer(u16(text))), uintptr(unsafe.Pointer(u16("Gremlets"))), mbIconInformation)
}

func (a *App) save() {
	if err := a.settings.Save(a.settingsP); err != nil {
		log.Printf("save settings: %v", err)
	}
}

func (a *App) syncOut() {
	a.settings.Out = a.settings.Out[:0]
	for _, c := range a.world.Creatures {
		a.settings.Out = append(a.settings.Out, a.names[c.ID])
	}
	a.save()
}

// rebuildMonitors (re)creates one overlay per monitor when the display layout changes.
func (a *App) rebuildMonitors(mons []monitor) {
	var b strings.Builder
	for _, m := range mons {
		fmt.Fprintf(&b, "%v|%v|%.2f;", m.bounds, m.work, m.scale)
	}
	if b.String() == a.monitorsKey && len(a.overlays) == len(mons) {
		return
	}
	a.monitorsKey = b.String()
	for _, o := range a.overlays {
		o.destroy()
	}
	a.overlays = nil
	screens := make([]sim.Screen, 0, len(mons))
	for _, m := range mons {
		o, err := newOverlay(a.inst, m.bounds)
		if err != nil {
			log.Printf("overlay for %v: %v", m.bounds, err)
			continue
		}
		a.overlays = append(a.overlays, o)
		screens = append(screens, sim.Screen{Bounds: m.bounds, Work: m.work, Scale: m.scale})
	}
	a.fullscreen = make([]bool, len(screens))
	if len(mons) > 0 {
		a.world.SetScale(mons[0].scale)
	}
	wins, _ := topWindows()
	a.world.SetEnv(sim.Env{Screens: screens, Windows: wins})
	log.Printf("monitors: %s", a.monitorsKey)
}

func (a *App) loop() {
	a.lastStep = time.Now()
	var m msgT
	for !a.quit {
		hz := a.world.DesiredHz()
		if a.settings.Hidden {
			hz = 2
		} else if a.world.Clock-a.world.RiddenMovedAt < 0.6 {
			hz = 60 // someone is riding a window that's being dragged
		} else if a.cursorNearCreature() {
			hz = math.Max(hz, 30) // so the pointer can grab or pet without a lag
		}
		wait := time.Duration(float64(time.Second)/hz) - time.Since(a.lastStep)
		if wait > 0 {
			pMsgWaitForMultipleObjectsEx.Call(0, 0, uintptr(wait.Milliseconds()), qsAllInput, mwmoInputAvailable)
		}
		for {
			r, _, _ := pPeekMessageW.Call(uintptr(unsafe.Pointer(&m)), 0, 0, 0, pmRemove)
			if r == 0 {
				break
			}
			if m.Message == wmQuit {
				a.quit = true
				break
			}
			pTranslateMessage.Call(uintptr(unsafe.Pointer(&m)))
			pDispatchMessageW.Call(uintptr(unsafe.Pointer(&m)))
		}
		if a.quit {
			break
		}
		if time.Since(a.lastStep) >= time.Duration(float64(time.Second)/hz) {
			a.tick()
		}
	}
}

func (a *App) cursorNearCreature() bool {
	cur, ok := cursorPos()
	if !ok {
		return false
	}
	for _, c := range a.world.Creatures {
		if c.Pos.Sub(cur).Len() < 300*a.world.U {
			return true
		}
	}
	return false
}

func (a *App) tick() {
	now := time.Now()
	dt := now.Sub(a.lastStep).Seconds()
	a.lastStep = now
	w := a.world

	if now.Sub(a.lastMon) > 3*time.Second || a.needRebuild {
		a.lastMon = now
		a.needRebuild = false
		a.rebuildMonitors(monitors())
	}
	// Windows: about 10 Hz, every tick for a moment after a window someone rides moves, slower when all asleep.
	every := 100 * time.Millisecond
	if w.Clock-w.RiddenMovedAt < 0.6 {
		every = 0
	} else if w.DesiredHz() < 10 {
		every = 300 * time.Millisecond
	}
	if now.Sub(a.lastWindows) >= every {
		a.lastWindows = now
		wins, front := topWindows()
		env := w.Env
		env.Windows = wins
		w.SetEnv(env)
		for i, s := range env.Screens {
			full := front != nil && front.MinX <= s.Bounds.MinX && front.MinY <= s.Bounds.MinY &&
				front.MaxX >= s.Bounds.MaxX && front.MaxY >= s.Bounds.MaxY
			if i < len(a.fullscreen) {
				a.fullscreen[i] = full
			}
		}
	}
	if now.Sub(a.lastSlow) > time.Second {
		a.lastSlow = now
		a.idle = idleSeconds()
		pace := sim.ClassifyExe(frontExe(), a.idle)
		w.Pace = pace
		w.SetAway(a.idle > 300)
	}
	if a.claudeRoot != "" && now.Sub(a.lastClaude) > 3*time.Second {
		a.lastClaude = now
		root := a.claudeRoot
		go func() { a.claudeOn.Store(app.ClaudeActive(root, 20*time.Second, time.Now())) }()
	}
	if now.Sub(a.lastTop) > 5*time.Second {
		a.lastTop = now
		for _, o := range a.overlays {
			o.keepOnTop()
		}
	}

	cur, ok := cursorPos()
	if ok {
		w.SetCursor(&cur)
	} else {
		w.SetCursor(nil)
	}
	w.SetClaude(a.claudeOn.Load(), w.ScreenOf(cur))
	if w.Dragging() && ok {
		w.DragTo(cur)
	}
	if !a.settings.Paused && !a.settings.Hidden {
		w.Step(dt)
	}

	// Click-through everywhere except on a Gremlet's opaque pixels.
	var over *sim.Creature
	if ok && !a.settings.Hidden && !a.settings.Paused {
		over = w.HitTest(cur)
	}
	for i, o := range a.overlays {
		show := !a.settings.Hidden && !(i < len(a.fullscreen) && a.fullscreen[i])
		o.setVisible(show)
		if !show {
			continue
		}
		o.setClickable(w.Dragging() || (over != nil && o.bounds.Contains(cur)))
		o.present(o.layer.Render(w, i, false))
	}
}

// --- window messages ---

func wndProc(hwnd, msg, wparam, lparam uintptr) uintptr {
	a := theApp
	if a == nil {
		r, _, _ := pDefWindowProcW.Call(hwnd, msg, wparam, lparam)
		return r
	}
	switch uint32(msg) {
	case wmMouseActivate:
		return maNoActivate
	case wmSetCursor:
		if hwnd != a.hidden {
			c, _, _ := pLoadCursorW.Call(0, idcHand)
			pSetCursor.Call(c)
			return 1
		}
	case wmLButtonDown:
		if cur, ok := cursorPos(); ok && a.world.Grab(cur) {
			pSetCapture.Call(hwnd)
		}
		return 0
	case wmMouseMove:
		if a.world.Dragging() {
			if cur, ok := cursorPos(); ok {
				a.world.DragTo(cur)
			}
		}
		return 0
	case wmLButtonUp:
		if a.world.Dragging() {
			cur, _ := cursorPos()
			a.world.Release(cur)
			pReleaseCapture.Call()
		}
		return 0
	case wmCaptureChanged:
		if a.world.Dragging() {
			cur, _ := cursorPos()
			a.world.Release(cur)
		}
		return 0
	case wmRButtonUp:
		if cur, ok := cursorPos(); ok {
			if c := a.world.HitTest(cur); c != nil {
				a.creatureMenu(c)
			}
		}
		return 0
	case wmTray:
		// NOTIFYICON_VERSION_4: a right click sends WM_RBUTTONUP *and* WM_CONTEXTMENU, so only answer one of them.
		switch loword(lparam) {
		case wmLButtonUp, wmContextMenu:
			a.trayMenu()
		}
		return 0
	case wmHotkey:
		a.toggleHidden()
		return 0
	case wmDisplayChange, wmDpiChanged:
		a.needRebuild = true
	case wmClose:
		if hwnd == a.hidden {
			a.quit = true
			pPostQuitMessage.Call(0)
			return 0
		}
	}
	if a.taskbarCreated != 0 && msg == a.taskbarCreated {
		a.tray.add() // Explorer restarted
		return 0
	}
	r, _, _ := pDefWindowProcW.Call(hwnd, msg, wparam, lparam)
	return r
}

func (a *App) toggleHidden() {
	a.settings.Hidden = !a.settings.Hidden
	a.save()
}

func (a *App) spawn(sp *sprite.Species) {
	var at *sim.Vec2
	if cur, ok := cursorPos(); ok {
		if i := a.world.ScreenOf(cur); i >= 0 {
			s := a.world.Env.Screens[i]
			x := math.Max(s.Work.MinX+60, math.Min(s.Work.MaxX-60, cur.X))
			at = &sim.Vec2{X: x, Y: s.Work.MinY + 120*a.world.U}
		}
	}
	c := a.world.Add(sp, at)
	a.names[c.ID] = sp.ID
	a.syncOut()
}

func (a *App) sendHome(c *sim.Creature) {
	a.world.Remove(c.ID)
	delete(a.names, c.ID)
	a.syncOut()
}

func (a *App) trayMenu() {
	actions := map[uintptr]func(){}
	var next uintptr
	m := newMenu(actions, &next)

	add := m.sub("Add a Gremlet")
	fams := map[string][]*sprite.Species{}
	for _, s := range a.species {
		fams[s.Family] = append(fams[s.Family], s)
	}
	keys := make([]string, 0, len(fams))
	for k := range fams {
		keys = append(keys, k)
	}
	sort.Slice(keys, func(i, j int) bool { return famLabel(keys[i]) < famLabel(keys[j]) })
	for _, k := range keys {
		sub := add.sub(famLabel(k))
		for _, s := range fams[k] {
			s := s
			sub.item(s.Name, false, true, func() { a.spawn(s) })
		}
	}
	add.separator()
	add.item("Surprise Me", false, true, func() { a.spawn(a.species[rand.Intn(len(a.species))]) })

	home := m.sub("Send One Home")
	if len(a.world.Creatures) == 0 {
		home.item("(nobody is out)", false, false, nil)
	}
	for _, c := range a.world.Creatures {
		c := c
		home.item(c.Species.Name, false, true, func() { a.sendHome(c) })
	}
	m.separator()
	a.phoneMenu(m.sub("AI Stats and iPhone"))
	m.separator()
	m.item("Pause", a.settings.Paused, true, func() { a.settings.Paused = !a.settings.Paused; a.save() })
	label := "Hide\tCtrl+Alt+G"
	if a.settings.Hidden {
		label = "Show\tCtrl+Alt+G"
	}
	m.item(label, false, true, a.toggleHidden)
	m.item("Start with Windows", autostartEnabled(), true, func() {
		if err := setAutostart(!autostartEnabled()); err != nil {
			log.Printf("autostart: %v", err)
		}
	})
	m.separator()
	m.item("Quit Gremlets", false, true, func() { a.quit = true })
	m.show(a.hidden)
}

func (a *App) creatureMenu(c *sim.Creature) {
	actions := map[uintptr]func(){}
	var next uintptr
	m := newMenu(actions, &next)
	m.item(c.Species.Name, false, false, nil)
	m.separator()
	m.item("Send Home", false, true, func() { a.sendHome(c) })
	m.show(a.hidden)
}

func famLabel(f string) string {
	if n, ok := familyNames[f]; ok {
		return n
	}
	if f == "" {
		return "Others"
	}
	return strings.ToUpper(f[:1]) + f[1:]
}

// --- Start with Windows ---

const runKey = `Software\Microsoft\Windows\CurrentVersion\Run`

func autostartEnabled() bool {
	k, err := registry.OpenKey(registry.CURRENT_USER, runKey, registry.QUERY_VALUE)
	if err != nil {
		return false
	}
	defer k.Close()
	_, _, err = k.GetStringValue("Gremlets")
	return err == nil
}

func setAutostart(on bool) error {
	k, _, err := registry.CreateKey(registry.CURRENT_USER, runKey, registry.SET_VALUE|registry.QUERY_VALUE)
	if err != nil {
		return err
	}
	defer k.Close()
	if !on {
		return k.DeleteValue("Gremlets")
	}
	exe, err := os.Executable()
	if err != nil {
		return err
	}
	return k.SetStringValue("Gremlets", `"`+exe+`"`)
}

// --- AI stats for the iPhone ---

func (a *App) startAIStats(dir string) {
	if a.settings.ComputerID == "" {
		a.settings.ComputerID = "pc-" + strconv.FormatInt(time.Now().UnixNano()^rand.Int63(), 36)
		a.save()
	}
	if a.settings.Phone != nil {
		p := *a.settings.Phone
		a.phone.Store(&p)
	}
	home, _ := os.UserHomeDir()
	paths := aistats.DefaultPaths(home, os.Getenv("LOCALAPPDATA"))
	sc := aistats.NewScanner(paths, filepath.Join(dir, "ai-usage.json"), time.Local)
	id := a.settings.ComputerID
	a.feed = aistats.NewFeed(sc, a.phone.Load, func() aistats.Computer { return computerStat(id) })
	a.stop = make(chan struct{})
	go func() {
		defer func() {
			if r := recover(); r != nil {
				log.Printf("ai stats stopped: %v", r)
			}
		}()
		a.feed.Run(a.stop)
	}()
}

func (a *App) phoneMenu(m *menu) {
	st := a.feed.Status()
	if !st.Scanned {
		m.item("Counting your AI use…", false, false, nil)
	} else {
		m.item("Today: "+aistats.FlexNumber(st.Today.Tokens())+" tokens · "+aistats.FlexDuration(st.Today.WorkingSeconds)+" working", false, false, nil)
		m.item("All time: "+aistats.FlexNumber(st.Life.Tokens())+" tokens · "+strconv.Itoa(st.Life.Prompts)+" prompts", false, false, nil)
		if st.Streak > 1 {
			m.item(strconv.Itoa(st.Streak)+"-day streak", false, false, nil)
		}
	}
	m.separator()
	if a.phone.Load() == nil {
		m.item("Connect iPhone…", false, true, a.connectPhone)
		return
	}
	switch {
	case st.LastErr != nil:
		m.item("Couldn't reach the relay; trying again", false, false, nil)
	case !st.SentAt.IsZero():
		m.item("Sent to iPhone "+ago(time.Since(st.SentAt)), false, false, nil)
	default:
		m.item("Sending to iPhone…", false, false, nil)
	}
	m.item("Send Now", false, true, a.feed.SendNow)
	m.item("Disconnect iPhone", false, true, func() {
		a.phone.Store(nil)
		a.settings.Phone = nil
		a.save()
	})
}

func ago(d time.Duration) string {
	switch {
	case d < time.Minute:
		return "just now"
	case d < time.Hour:
		return strconv.Itoa(int(d.Minutes())) + " min ago"
	}
	return strconv.Itoa(int(d.Hours())) + " h ago"
}

func (a *App) connectPhone() {
	p, ok := aistats.ParsePairing(clipboardText(a.hidden))
	if !ok {
		msgBox("Copy your Gremlets code first, then pick Connect iPhone… again.\n\n" +
			"On the iPhone: open Gremlets and tap Copy Code (or Send Code to send it to yourself), then copy it on this PC.\n" +
			"The code looks like abcd1234efgh-xxxxxxxx… or starts with gremlets://")
		return
	}
	a.settings.Phone = &p
	a.save()
	a.phone.Store(&p)
	a.feed.Forget()
	a.feed.SendNow()
	msgBox("Connected. This PC's AI stats will show on your iPhone's Stats tab in a minute or two, " +
		"and update about every 20 minutes. Only numbers are sent, sealed with your code; never what you wrote.")
}
