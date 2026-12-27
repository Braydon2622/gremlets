package win

import (
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"unsafe"

	"golang.org/x/sys/windows"

	"gremlets/internal/sim"
)

// Reading the desktop: monitors, top-level windows (positions only, never titles or contents), the cursor,
// the front app's executable name and how long since the last key or click.

type monitor struct {
	bounds, work sim.Rect
	scale        float64
	primary      bool
}

var (
	enumMu       sync.Mutex
	enumMonitors []monitor
	enumWindows  []sim.Window
	enumOwnPID   uint32
	enumFront    uintptr
	enumFullscr  []sim.Rect
	monitorCB    = windows.NewCallback(monitorEnumProc)
	windowCB     = windows.NewCallback(windowEnumProc)
)

func toRect(r rect) sim.Rect {
	return sim.Rect{MinX: float64(r.Left), MinY: float64(r.Top), MaxX: float64(r.Right), MaxY: float64(r.Bottom)}
}

func monitorEnumProc(hmon, hdc, lprc, lparam uintptr) uintptr {
	var mi monitorInfo
	mi.Size = uint32(unsafe.Sizeof(mi))
	if r, _, _ := pGetMonitorInfoW.Call(hmon, uintptr(unsafe.Pointer(&mi))); r == 0 {
		return 1
	}
	scale := 1.0
	if pGetDpiForMonitor.Find() == nil {
		var dx, dy uint32
		if r, _, _ := pGetDpiForMonitor.Call(hmon, 0, uintptr(unsafe.Pointer(&dx)), uintptr(unsafe.Pointer(&dy))); r == 0 && dx > 0 {
			scale = float64(dx) / 96
		}
	}
	enumMonitors = append(enumMonitors, monitor{bounds: toRect(mi.Monitor), work: toRect(mi.Work), scale: scale, primary: mi.Flags&monitorPrim != 0})
	return 1
}

// monitors lists the displays, the primary first.
func monitors() []monitor {
	enumMu.Lock()
	defer enumMu.Unlock()
	enumMonitors = nil
	pEnumDisplayMonitors.Call(0, 0, monitorCB, 0)
	out := enumMonitors
	sort.SliceStable(out, func(i, j int) bool { return out[i].primary && !out[j].primary })
	return out
}

var skipClasses = map[string]bool{
	"Progman": true, "WorkerW": true, "Shell_TrayWnd": true, "Shell_SecondaryTrayWnd": true,
	"Windows.UI.Core.CoreWindow": true, "XamlExplorerHostIslandWindow": true, "NotifyIconOverflowWindow": true,
	"TopLevelWindowForOverflowXamlIsland": true, "#32768": true, "tooltips_class32": true, "Gremlets.Overlay": true,
	"Gremlets.Hidden": true, "ForegroundStaging": true, "MultitaskingViewFrame": true, "EdgeUiInputTopWndClass": true,
}

func className(h uintptr) string {
	var buf [128]uint16
	n, _, _ := pGetClassNameW.Call(h, uintptr(unsafe.Pointer(&buf[0])), uintptr(len(buf)))
	return windows.UTF16ToString(buf[:n])
}

func windowEnumProc(h, lparam uintptr) uintptr {
	if v, _, _ := pIsWindowVisible.Call(h); v == 0 {
		return 1
	}
	if v, _, _ := pIsIconic.Call(h); v != 0 {
		return 1
	}
	var pid uint32
	windows.GetWindowThreadProcessId(windows.HWND(h), &pid)
	if pid == enumOwnPID {
		return 1
	}
	ex, _, _ := pGetWindowLongPtrW.Call(h, gwlExStyleArg)
	if ex&wsExToolWindow != 0 || (ex&wsExTransparent != 0 && ex&wsExLayered != 0) {
		return 1
	}
	var cloaked uint32
	if pDwmGetWindowAttribute.Find() == nil {
		if r, _, _ := pDwmGetWindowAttribute.Call(h, dwmwaCloaked, uintptr(unsafe.Pointer(&cloaked)), 4); r == 0 && cloaked != 0 {
			return 1
		}
	}
	cls := className(h)
	if skipClasses[cls] {
		return 1
	}
	var r rect
	ok := false
	if pDwmGetWindowAttribute.Find() == nil {
		if res, _, _ := pDwmGetWindowAttribute.Call(h, dwmwaExtendedFrameBounds, uintptr(unsafe.Pointer(&r)), unsafe.Sizeof(r)); res == 0 {
			ok = true
		}
	}
	if !ok {
		if res, _, _ := pGetWindowRect.Call(h, uintptr(unsafe.Pointer(&r))); res == 0 {
			return 1
		}
	}
	sr := toRect(r)
	if sr.W() < 2 || sr.H() < 2 {
		return 1
	}
	if h == enumFront {
		// Full screen means no caption (a game, a video, a slideshow), not just a maximised window.
		if style, _, _ := pGetWindowLongPtrW.Call(h, gwlStyleArg); style&wsCaption != wsCaption {
			enumFullscr = append(enumFullscr, sr)
		}
	}
	enumWindows = append(enumWindows, sim.Window{ID: int64(h), Rect: sr})
	return 1
}

// topWindows lists visible, non-minimised, non-cloaked top-level windows of other apps, front to back, and the
// rect of the foreground window (for full-screen detection).
func topWindows() ([]sim.Window, *sim.Rect) {
	enumMu.Lock()
	defer enumMu.Unlock()
	enumWindows = enumWindows[:0]
	enumFullscr = enumFullscr[:0]
	enumOwnPID = windows.GetCurrentProcessId()
	enumFront, _, _ = pGetForegroundWindow.Call()
	pEnumWindows.Call(windowCB, 0)
	out := make([]sim.Window, len(enumWindows))
	copy(out, enumWindows)
	var front *sim.Rect
	if len(enumFullscr) > 0 {
		r := enumFullscr[0]
		front = &r
	}
	return out, front
}

func cursorPos() (sim.Vec2, bool) {
	var pt point
	if r, _, _ := pGetCursorPos.Call(uintptr(unsafe.Pointer(&pt))); r == 0 {
		return sim.Vec2{}, false
	}
	return sim.Vec2{X: float64(pt.X), Y: float64(pt.Y)}, true
}

// idleSeconds is the time since the last keyboard or mouse input.
func idleSeconds() float64 {
	li := lastInputInfo{Size: uint32(unsafe.Sizeof(lastInputInfo{}))}
	if r, _, _ := pGetLastInputInfo.Call(uintptr(unsafe.Pointer(&li))); r == 0 {
		return 0
	}
	now, _, _ := pGetTickCount.Call()
	return float64(uint32(now)-li.Time) / 1000
}

var exeCache = map[uint32]string{}

// frontExe is the executable name (lower case, no folder) of the app in front. Only the name: never its window
// title or anything inside it.
func frontExe() string {
	h, _, _ := pGetForegroundWindow.Call()
	if h == 0 {
		return ""
	}
	var pid uint32
	windows.GetWindowThreadProcessId(windows.HWND(h), &pid)
	if pid == 0 {
		return ""
	}
	if n, ok := exeCache[pid]; ok {
		return n
	}
	ph, err := windows.OpenProcess(processQueryLimited, false, pid)
	if err != nil {
		return ""
	}
	defer windows.CloseHandle(ph)
	buf := make([]uint16, windows.MAX_PATH*2)
	n := uint32(len(buf))
	if err := windows.QueryFullProcessImageName(ph, 0, &buf[0], &n); err != nil {
		return ""
	}
	full := windows.UTF16ToString(buf[:n])
	name := strings.ToLower(filepath.Base(strings.ReplaceAll(full, `\`, "/")))
	// Keep the Steam library hint (games) without keeping the path.
	if strings.Contains(strings.ToLower(full), `\steamapps\common\`) {
		name = "/steamapps/common/" + name
	}
	if len(exeCache) > 256 {
		exeCache = map[uint32]string{}
	}
	exeCache[pid] = name
	return name
}
