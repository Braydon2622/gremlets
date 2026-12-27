// Package win is the Windows front end: layered overlay windows, the tray icon, the hotkey and reading the
// desktop (monitors, windows, cursor, the front app's exe name, idle time). Everything else lives in the
// platform-independent packages.
package win

import (
	"syscall"
	"unsafe"

	"golang.org/x/sys/windows"
)

var (
	user32   = windows.NewLazySystemDLL("user32.dll")
	gdi32    = windows.NewLazySystemDLL("gdi32.dll")
	shell32  = windows.NewLazySystemDLL("shell32.dll")
	dwmapi   = windows.NewLazySystemDLL("dwmapi.dll")
	shcore   = windows.NewLazySystemDLL("shcore.dll")
	kernel32 = windows.NewLazySystemDLL("kernel32.dll")

	pRegisterClassExW              = user32.NewProc("RegisterClassExW")
	pCreateWindowExW               = user32.NewProc("CreateWindowExW")
	pDestroyWindow                 = user32.NewProc("DestroyWindow")
	pDefWindowProcW                = user32.NewProc("DefWindowProcW")
	pShowWindow                    = user32.NewProc("ShowWindow")
	pSetWindowPos                  = user32.NewProc("SetWindowPos")
	pGetWindowLongPtrW             = user32.NewProc("GetWindowLongPtrW")
	pSetWindowLongPtrW             = user32.NewProc("SetWindowLongPtrW")
	pPeekMessageW                  = user32.NewProc("PeekMessageW")
	pTranslateMessage              = user32.NewProc("TranslateMessage")
	pDispatchMessageW              = user32.NewProc("DispatchMessageW")
	pPostMessageW                  = user32.NewProc("PostMessageW")
	pPostQuitMessage               = user32.NewProc("PostQuitMessage")
	pMsgWaitForMultipleObjectsEx   = user32.NewProc("MsgWaitForMultipleObjectsEx")
	pUpdateLayeredWindow           = user32.NewProc("UpdateLayeredWindow")
	pUpdateLayeredWindowIndirect   = user32.NewProc("UpdateLayeredWindowIndirect")
	pGetDC                         = user32.NewProc("GetDC")
	pReleaseDC                     = user32.NewProc("ReleaseDC")
	pGetCursorPos                  = user32.NewProc("GetCursorPos")
	pSetCapture                    = user32.NewProc("SetCapture")
	pReleaseCapture                = user32.NewProc("ReleaseCapture")
	pEnumDisplayMonitors           = user32.NewProc("EnumDisplayMonitors")
	pGetMonitorInfoW               = user32.NewProc("GetMonitorInfoW")
	pEnumWindows                   = user32.NewProc("EnumWindows")
	pIsWindowVisible               = user32.NewProc("IsWindowVisible")
	pIsIconic                      = user32.NewProc("IsIconic")
	pGetWindowRect                 = user32.NewProc("GetWindowRect")
	pGetClassNameW                 = user32.NewProc("GetClassNameW")
	pGetForegroundWindow           = user32.NewProc("GetForegroundWindow")
	pSetForegroundWindow           = user32.NewProc("SetForegroundWindow")
	pGetLastInputInfo              = user32.NewProc("GetLastInputInfo")
	pRegisterHotKey                = user32.NewProc("RegisterHotKey")
	pUnregisterHotKey              = user32.NewProc("UnregisterHotKey")
	pCreatePopupMenu               = user32.NewProc("CreatePopupMenu")
	pAppendMenuW                   = user32.NewProc("AppendMenuW")
	pTrackPopupMenu                = user32.NewProc("TrackPopupMenu")
	pDestroyMenu                   = user32.NewProc("DestroyMenu")
	pLoadCursorW                   = user32.NewProc("LoadCursorW")
	pSetCursor                     = user32.NewProc("SetCursor")
	pCreateIconIndirect            = user32.NewProc("CreateIconIndirect")
	pDestroyIcon                   = user32.NewProc("DestroyIcon")
	pRegisterWindowMessageW        = user32.NewProc("RegisterWindowMessageW")
	pSetProcessDpiAwarenessContext = user32.NewProc("SetProcessDpiAwarenessContext")
	pGetSystemMetrics              = user32.NewProc("GetSystemMetrics")
	pMessageBoxW                   = user32.NewProc("MessageBoxW")

	pCreateCompatibleDC = gdi32.NewProc("CreateCompatibleDC")
	pDeleteDC           = gdi32.NewProc("DeleteDC")
	pCreateDIBSection   = gdi32.NewProc("CreateDIBSection")
	pCreateBitmap       = gdi32.NewProc("CreateBitmap")
	pSelectObject       = gdi32.NewProc("SelectObject")
	pDeleteObject       = gdi32.NewProc("DeleteObject")
	pGdiFlush           = gdi32.NewProc("GdiFlush")

	pShellNotifyIconW = shell32.NewProc("Shell_NotifyIconW")

	pDwmGetWindowAttribute = dwmapi.NewProc("DwmGetWindowAttribute")
	pGetDpiForMonitor      = shcore.NewProc("GetDpiForMonitor")

	pGetModuleHandleW = kernel32.NewProc("GetModuleHandleW")
	pGetTickCount     = kernel32.NewProc("GetTickCount")
)

const (
	wsPopup   = 0x80000000
	wsCaption = 0x00C00000

	wsExLayered     = 0x00080000
	wsExTransparent = 0x00000020
	wsExToolWindow  = 0x00000080
	wsExTopmost     = 0x00000008
	wsExNoActivate  = 0x08000000

	swHide           = 0
	swShowNoActivate = 4

	swpNoSize     = 0x0001
	swpNoMove     = 0x0002
	swpNoActivate = 0x0010

	pmRemove = 0x0001

	qsAllInput         = 0x04FF
	mwmoInputAvailable = 0x0004

	ulwAlpha    = 0x00000002
	acSrcOver   = 0x00
	acSrcAlpha  = 0x01
	dibRGB      = 0
	monitorPrim = 1

	wmDestroy        = 0x0002
	wmClose          = 0x0010
	wmSetCursor      = 0x0020
	wmMouseActivate  = 0x0021
	wmDisplayChange  = 0x007E
	wmCommand        = 0x0111
	wmMouseMove      = 0x0200
	wmLButtonDown    = 0x0201
	wmLButtonUp      = 0x0202
	wmRButtonUp      = 0x0205
	wmCaptureChanged = 0x0215
	wmDpiChanged     = 0x02E0
	wmHotkey         = 0x0312
	wmContextMenu    = 0x007B
	wmNull           = 0x0000
	wmApp            = 0x8000
	wmTray           = wmApp + 1
	wmQuit           = 0x0012

	maNoActivate = 3

	modAlt      = 0x0001
	modControl  = 0x0002
	modNoRepeat = 0x4000

	mfString    = 0x0000
	mfPopup     = 0x0010
	mfSeparator = 0x0800
	mfChecked   = 0x0008
	mfGrayed    = 0x0001

	tpmRightButton = 0x0002
	tpmReturnCmd   = 0x0100
	tpmBottomAlign = 0x0020

	nimAdd        = 0
	nimModify     = 1
	nimDelete     = 2
	nimSetVersion = 4
	nifMessage    = 0x1
	nifIcon       = 0x2
	nifTip        = 0x4
	nifShowTip    = 0x80

	idcArrow = 32512
	idcHand  = 32649

	smCxSmIcon = 49

	dwmwaExtendedFrameBounds = 9
	dwmwaCloaked             = 14

	processQueryLimited = 0x1000

	mbIconInformation = 0x40
)

// gwlExStyleArg is GWL_EXSTYLE (-20) as a uintptr argument.
var gwlExStyleArg = ^uintptr(19)

// gwlStyleArg is GWL_STYLE (-16).
var gwlStyleArg = ^uintptr(15)

type point struct{ X, Y int32 }

type rect struct{ Left, Top, Right, Bottom int32 }

type size struct{ CX, CY int32 }

type msgT struct {
	Hwnd    uintptr
	Message uint32
	WParam  uintptr
	LParam  uintptr
	Time    uint32
	Pt      point
	Private uint32
}

type wndClassEx struct {
	Size       uint32
	Style      uint32
	WndProc    uintptr
	ClsExtra   int32
	WndExtra   int32
	Instance   uintptr
	Icon       uintptr
	Cursor     uintptr
	Background uintptr
	MenuName   *uint16
	ClassName  *uint16
	IconSm     uintptr
}

type monitorInfo struct {
	Size    uint32
	Monitor rect
	Work    rect
	Flags   uint32
}

type bitmapInfoHeader struct {
	Size          uint32
	Width         int32
	Height        int32
	Planes        uint16
	BitCount      uint16
	Compression   uint32
	SizeImage     uint32
	XPelsPerMeter int32
	YPelsPerMeter int32
	ClrUsed       uint32
	ClrImportant  uint32
}

type blendFunction struct {
	BlendOp             byte
	BlendFlags          byte
	SourceConstantAlpha byte
	AlphaFormat         byte
}

type updateLayeredWindowInfo struct {
	Size     uint32
	HdcDst   uintptr
	PptDst   *point
	Psize    *size
	HdcSrc   uintptr
	PptSrc   *point
	CrKey    uint32
	Pblend   *blendFunction
	Flags    uint32
	PrcDirty *rect
}

type iconInfo struct {
	FIcon    int32
	XHotspot uint32
	YHotspot uint32
	HbmMask  uintptr
	HbmColor uintptr
}

type notifyIconData struct {
	Size            uint32
	Hwnd            uintptr
	ID              uint32
	Flags           uint32
	CallbackMessage uint32
	Icon            uintptr
	Tip             [128]uint16
	State           uint32
	StateMask       uint32
	Info            [256]uint16
	Version         uint32
	InfoTitle       [64]uint16
	InfoFlags       uint32
	GUIDItem        windows.GUID
	BalloonIcon     uintptr
}

type lastInputInfo struct {
	Size uint32
	Time uint32
}

func u16(s string) *uint16 {
	p, _ := syscall.UTF16PtrFromString(s)
	return p
}

// Pointers are passed to procs as uintptr(unsafe.Pointer(&x)) written directly in the Call argument list:
// LazyProc.Call is go:uintptrescapes, which keeps the pointee alive and in place for the call.
var _ = unsafe.Pointer(nil)

func loword(v uintptr) uint32 { return uint32(v) & 0xFFFF }
