package win

import (
	"fmt"
	"image"
	"unsafe"

	"gremlets/internal/render"
	"gremlets/internal/sim"
)

// overlay is one transparent, topmost, click-through tool window covering a monitor. It shows a premultiplied
// BGRA DIB section through UpdateLayeredWindow; render.Layer draws straight into the DIB's memory.
type overlay struct {
	hwnd      uintptr
	memDC     uintptr
	bmp       uintptr
	oldBmp    uintptr
	layer     *render.Layer
	bounds    sim.Rect
	clickable bool
	shown     bool // the window is on screen
	hidden    bool // kept off screen (Ctrl+Alt+G, or a full-screen app on this monitor)
}

const overlayClass = "Gremlets.Overlay"

func newOverlay(inst uintptr, b sim.Rect) (*overlay, error) {
	w, h := int32(b.W()), int32(b.H())
	if w <= 0 || h <= 0 {
		return nil, fmt.Errorf("empty monitor")
	}
	ex := uintptr(wsExLayered | wsExTransparent | wsExToolWindow | wsExTopmost | wsExNoActivate)
	hwnd, _, err := pCreateWindowExW.Call(ex, uintptr(unsafe.Pointer(u16(overlayClass))), uintptr(unsafe.Pointer(u16("Gremlets"))),
		wsPopup, uintptr(int32(b.MinX)), uintptr(int32(b.MinY)), uintptr(w), uintptr(h), 0, 0, inst, 0)
	if hwnd == 0 {
		return nil, fmt.Errorf("CreateWindowEx: %v", err)
	}
	screen, _, _ := pGetDC.Call(0)
	memDC, _, _ := pCreateCompatibleDC.Call(screen)
	pReleaseDC.Call(0, screen)
	bi := bitmapInfoHeader{Width: w, Height: -h, Planes: 1, BitCount: 32, Compression: dibRGB}
	bi.Size = uint32(unsafe.Sizeof(bi))
	var bits unsafe.Pointer
	bmp, _, err := pCreateDIBSection.Call(memDC, uintptr(unsafe.Pointer(&bi)), dibRGB, uintptr(unsafe.Pointer(&bits)), 0, 0)
	if bmp == 0 || bits == nil {
		pDeleteDC.Call(memDC)
		pDestroyWindow.Call(hwnd)
		return nil, fmt.Errorf("CreateDIBSection: %v", err)
	}
	old, _, _ := pSelectObject.Call(memDC, bmp)
	o := &overlay{hwnd: hwnd, memDC: memDC, bmp: bmp, oldBmp: old, bounds: b}
	o.layer = render.NewLayer(b)
	// Draw straight into the DIB.
	o.layer.Pix = unsafe.Slice((*byte)(bits), int(w)*int(h)*4)
	clear(o.layer.Pix)
	return o, nil
}

// present pushes the dirty rectangle (local pixels) to the screen.
func (o *overlay) present(dirty image.Rectangle) {
	if dirty.Empty() {
		return
	}
	pGdiFlush.Call()
	dst := point{int32(o.bounds.MinX), int32(o.bounds.MinY)}
	sz := size{int32(o.bounds.W()), int32(o.bounds.H())}
	src := point{}
	blend := blendFunction{BlendOp: acSrcOver, SourceConstantAlpha: 255, AlphaFormat: acSrcAlpha}
	dr := rect{int32(dirty.Min.X), int32(dirty.Min.Y), int32(dirty.Max.X), int32(dirty.Max.Y)}
	info := updateLayeredWindowInfo{PptDst: &dst, Psize: &sz, HdcSrc: o.memDC, PptSrc: &src, Pblend: &blend, Flags: ulwAlpha, PrcDirty: &dr}
	info.Size = uint32(unsafe.Sizeof(info))
	ok := uintptr(0)
	if pUpdateLayeredWindowIndirect.Find() == nil {
		ok, _, _ = pUpdateLayeredWindowIndirect.Call(o.hwnd, uintptr(unsafe.Pointer(&info)))
	}
	if ok == 0 {
		// Fall back to pushing the whole picture.
		pUpdateLayeredWindow.Call(o.hwnd, 0, uintptr(unsafe.Pointer(&dst)), uintptr(unsafe.Pointer(&sz)), o.memDC,
			uintptr(unsafe.Pointer(&src)), 0, uintptr(unsafe.Pointer(&blend)), ulwAlpha)
	}
	if !o.shown && !o.hidden {
		pShowWindow.Call(o.hwnd, swShowNoActivate)
		o.shown = true
	}
}

// setClickable turns click-through off while the pointer is over a Gremlet, and back on when it leaves.
func (o *overlay) setClickable(on bool) {
	if on == o.clickable {
		return
	}
	o.clickable = on
	ex, _, _ := pGetWindowLongPtrW.Call(o.hwnd, gwlExStyleArg)
	if on {
		ex &^= wsExTransparent
	} else {
		ex |= wsExTransparent
	}
	pSetWindowLongPtrW.Call(o.hwnd, gwlExStyleArg, ex)
}

func (o *overlay) setVisible(v bool) {
	o.hidden = !v
	if v && !o.shown {
		pShowWindow.Call(o.hwnd, swShowNoActivate)
		o.shown = true
	} else if !v && o.shown {
		o.setClickable(false)
		pShowWindow.Call(o.hwnd, swHide)
		o.shown = false
	}
}

// keepOnTop re-asserts topmost (other topmost windows come and go).
func (o *overlay) keepOnTop() {
	hwndTopmost := ^uintptr(0) // HWND_TOPMOST = -1
	pSetWindowPos.Call(o.hwnd, hwndTopmost, 0, 0, 0, 0, swpNoMove|swpNoSize|swpNoActivate)
}

func (o *overlay) destroy() {
	pSelectObject.Call(o.memDC, o.oldBmp)
	pDeleteObject.Call(o.bmp)
	pDeleteDC.Call(o.memDC)
	pDestroyWindow.Call(o.hwnd)
	o.layer.Pix = nil
}
