package win

import (
	"image"
	"unsafe"

	"golang.org/x/sys/windows"
)

// makeIcon turns an NRGBA picture into an HICON (32-bit colour with alpha, plus an empty mask).
func makeIcon(img *image.NRGBA) uintptr {
	w, h := img.Rect.Dx(), img.Rect.Dy()
	bi := bitmapInfoHeader{Width: int32(w), Height: -int32(h), Planes: 1, BitCount: 32, Compression: dibRGB}
	bi.Size = uint32(unsafe.Sizeof(bi))
	screen, _, _ := pGetDC.Call(0)
	var bits unsafe.Pointer
	color, _, _ := pCreateDIBSection.Call(screen, uintptr(unsafe.Pointer(&bi)), dibRGB, uintptr(unsafe.Pointer(&bits)), 0, 0)
	pReleaseDC.Call(0, screen)
	if color == 0 || bits == nil {
		return 0
	}
	dst := unsafe.Slice((*byte)(bits), w*h*4)
	for i := 0; i < w*h; i++ {
		s := img.Pix[i*4 : i*4+4]
		dst[i*4+0], dst[i*4+1], dst[i*4+2], dst[i*4+3] = s[2], s[1], s[0], s[3]
	}
	maskBits := make([]byte, ((w+15)/16*2)*h) // all zero: the alpha channel decides
	mask, _, _ := pCreateBitmap.Call(uintptr(w), uintptr(h), 1, 1, uintptr(unsafe.Pointer(&maskBits[0])))
	ii := iconInfo{FIcon: 1, HbmMask: mask, HbmColor: color}
	icon, _, _ := pCreateIconIndirect.Call(uintptr(unsafe.Pointer(&ii)))
	pDeleteObject.Call(color)
	pDeleteObject.Call(mask)
	return icon
}

type tray struct {
	hwnd uintptr
	icon uintptr
}

func (t *tray) data() notifyIconData {
	var d notifyIconData
	d.Size = uint32(unsafe.Sizeof(d))
	d.Hwnd = t.hwnd
	d.ID = 1
	d.Flags = nifMessage | nifIcon | nifTip | nifShowTip
	d.CallbackMessage = wmTray
	d.Icon = t.icon
	tip, _ := windows.UTF16FromString("Gremlets")
	copy(d.Tip[:], tip)
	return d
}

func (t *tray) add() {
	d := t.data()
	pShellNotifyIconW.Call(nimAdd, uintptr(unsafe.Pointer(&d)))
	d.Version = 4 // NOTIFYICON_VERSION_4
	pShellNotifyIconW.Call(nimSetVersion, uintptr(unsafe.Pointer(&d)))
}

func (t *tray) remove() {
	d := t.data()
	pShellNotifyIconW.Call(nimDelete, uintptr(unsafe.Pointer(&d)))
}

// menu is a popup menu under construction; items map command IDs to actions.
type menu struct {
	h       uintptr
	actions map[uintptr]func()
	next    *uintptr
}

func newMenu(actions map[uintptr]func(), next *uintptr) *menu {
	h, _, _ := pCreatePopupMenu.Call()
	return &menu{h: h, actions: actions, next: next}
}

func (m *menu) item(label string, checked, enabled bool, f func()) {
	flags := uintptr(mfString)
	if checked {
		flags |= mfChecked
	}
	if !enabled {
		flags |= mfGrayed
	}
	*m.next++
	id := *m.next
	m.actions[id] = f
	pAppendMenuW.Call(m.h, flags, id, uintptr(unsafe.Pointer(u16(label))))
}

func (m *menu) sub(label string) *menu {
	s := newMenu(m.actions, m.next)
	pAppendMenuW.Call(m.h, mfPopup, s.h, uintptr(unsafe.Pointer(u16(label))))
	return s
}

func (m *menu) separator() { pAppendMenuW.Call(m.h, mfSeparator, 0, 0) }

// show pops the menu up at the cursor and runs the chosen action.
func (m *menu) show(owner uintptr) {
	var pt point
	pGetCursorPos.Call(uintptr(unsafe.Pointer(&pt)))
	// The usual tray-menu dance: be in front so the menu closes when you click elsewhere.
	pSetForegroundWindow.Call(owner)
	cmd, _, _ := pTrackPopupMenu.Call(m.h, tpmRightButton|tpmReturnCmd|tpmBottomAlign, uintptr(pt.X), uintptr(pt.Y), 0, owner, 0)
	pPostMessageW.Call(owner, wmNull, 0, 0)
	pDestroyMenu.Call(m.h) // destroys the submenus too
	if f, ok := m.actions[cmd]; ok && cmd != 0 {
		f()
	}
}
