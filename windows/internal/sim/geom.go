// Package sim is the platform-independent Gremlets engine: physics, surfaces, behaviour, the garden and input.
//
// Coordinates are global desktop pixels, y pointing down (Windows virtual-screen space). A creature's Pos is the
// middle of its feet. U is the DPI scale (1 at 96 DPI): speeds and sizes in "points" are multiplied by it.
package sim

import "math"

// Vec2 is a point or a vector.
type Vec2 struct{ X, Y float64 }

func (a Vec2) Add(b Vec2) Vec2    { return Vec2{a.X + b.X, a.Y + b.Y} }
func (a Vec2) Sub(b Vec2) Vec2    { return Vec2{a.X - b.X, a.Y - b.Y} }
func (a Vec2) Mul(k float64) Vec2 { return Vec2{a.X * k, a.Y * k} }
func (a Vec2) Len() float64       { return math.Hypot(a.X, a.Y) }
func (a Vec2) Finite() bool {
	return !math.IsNaN(a.X) && !math.IsNaN(a.Y) && !math.IsInf(a.X, 0) && !math.IsInf(a.Y, 0)
}

// Rect is an axis-aligned rectangle, Min inclusive, Max exclusive.
type Rect struct{ MinX, MinY, MaxX, MaxY float64 }

func (r Rect) W() float64 { return r.MaxX - r.MinX }
func (r Rect) H() float64 { return r.MaxY - r.MinY }
func (r Rect) Contains(p Vec2) bool {
	return p.X >= r.MinX && p.X < r.MaxX && p.Y >= r.MinY && p.Y < r.MaxY
}
func (r Rect) Empty() bool { return r.MaxX <= r.MinX || r.MaxY <= r.MinY }
func (r Rect) Offset(d Vec2) Rect {
	return Rect{r.MinX + d.X, r.MinY + d.Y, r.MaxX + d.X, r.MaxY + d.Y}
}

func clamp(v, lo, hi float64) float64 {
	if hi < lo {
		return (lo + hi) / 2
	}
	return math.Max(lo, math.Min(hi, v))
}

func sign(v float64) float64 {
	if v < 0 {
		return -1
	}
	return 1
}
