package sim

import "sort"

// Screen is one monitor: its full rect, its work area (without the taskbar) and its DPI scale (DPI / 96).
type Screen struct {
	Bounds Rect
	Work   Rect
	Scale  float64
}

// Window is a visible top-level window, as the platform layer reports it.
type Window struct {
	ID   int64
	Rect Rect
}

// Env is everything the world needs from the desktop. Windows are front to back.
type Env struct {
	Screens []Screen
	Windows []Window
}

// SurfaceKind says what a surface is.
type SurfaceKind int

const (
	Floor SurfaceKind = iota
	WindowTop
)

// Surface is a one-way platform: things fall through from below and land on it from above.
type Surface struct {
	Owner      int64 // window ID (> 0) or FloorOwner(screen) (< 0)
	Kind       SurfaceKind
	Y          float64
	MinX, MaxX float64
}

func (s Surface) Supports(x float64) bool { return x >= s.MinX && x <= s.MaxX }
func (s Surface) Width() float64          { return s.MaxX - s.MinX }

// FloorOwner is the owner ID of screen i's floor.
func FloorOwner(i int) int64 { return -1 - int64(i) }

// IsFloor reports whether an owner ID is a floor.
func IsFloor(owner int64) bool { return owner < 0 }

// BuildSurfaces turns screens and windows into platforms: every work area's bottom edge (the top of the taskbar),
// and the visible part of every window's top edge (minus whatever windows in front cover at that height).
func BuildSurfaces(env Env, u float64) []Surface {
	var out []Surface
	for i, s := range env.Screens {
		out = append(out, Surface{Owner: FloorOwner(i), Kind: Floor, Y: s.Work.MaxY, MinX: s.Work.MinX, MaxX: s.Work.MaxX})
	}
	minSeg := 24 * u
	for i, w := range env.Windows {
		r := w.Rect
		if r.W() < 60*u || r.H() < 40*u {
			continue
		}
		y := r.MinY
		scr := screenAt(env.Screens, Vec2{(r.MinX + r.MaxX) / 2, y + 1})
		if scr < 0 {
			continue
		}
		s := env.Screens[scr]
		// Too close to the top of the screen (a maximised window): no room to stand. Below the floor: nothing to see.
		if y < s.Bounds.MinY+70*u || y > s.Work.MaxY-30*u {
			continue
		}
		segs := [][2]float64{{maxf(r.MinX, s.Bounds.MinX), minf(r.MaxX, s.Bounds.MaxX)}}
		for _, f := range env.Windows[:i] {
			fr := f.Rect
			if fr.MinY <= y+1 && fr.MaxY > y-1 {
				segs = subtract(segs, fr.MinX, fr.MaxX)
			}
		}
		for _, sg := range segs {
			if sg[1]-sg[0] >= minSeg {
				out = append(out, Surface{Owner: w.ID, Kind: WindowTop, Y: y, MinX: sg[0], MaxX: sg[1]})
			}
		}
	}
	return out
}

// subtract removes [a, b) from every interval.
func subtract(segs [][2]float64, a, b float64) [][2]float64 {
	var out [][2]float64
	for _, s := range segs {
		if b <= s[0] || a >= s[1] {
			out = append(out, s)
			continue
		}
		if a > s[0] {
			out = append(out, [2]float64{s[0], a})
		}
		if b < s[1] {
			out = append(out, [2]float64{b, s[1]})
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i][0] < out[j][0] })
	return out
}

func screenAt(screens []Screen, p Vec2) int {
	for i, s := range screens {
		if s.Bounds.Contains(p) {
			return i
		}
	}
	return -1
}

func maxf(a, b float64) float64 {
	if a > b {
		return a
	}
	return b
}

func minf(a, b float64) float64 {
	if a < b {
		return a
	}
	return b
}
