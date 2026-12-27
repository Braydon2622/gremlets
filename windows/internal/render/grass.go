package render

import (
	"image"
	"math"

	"gremlets/internal/sim"
)

// Grass colours: always green and vibrant (always summer).
const (
	mossDeep  = 0x3E7A34
	mossMid   = 0x5E9E46
	mossLight = 0x8BD66A
	mossPale  = 0xB6E28A
)

// GrassBase is the row of the carpet that sits on the floor line; rows below it hang over the edge.
const GrassBase = 3

// GrassHeight is the carpet's height in art pixels.
const GrassHeight = 16

var petals = []uint32{0xFF8FB1, 0xFFE45C, 0xFFFFFF, 0xB98CFF, 0x8FD3FF}

// Carpet draws the grass strip `length` art pixels long: lumpy moss along a baseline with a few drips over the
// edge, flowers, ferns and tufts, thinning out into odd tufts at both ends instead of a hard cut. The planted
// flowers are drawn on top at their stage. x positions of flowers are in art pixels.
func Carpet(length int, seed uint64, flowers []GrassFlower) *image.NRGBA {
	w, h, base := max(8, length), GrassHeight, GrassBase
	density := 0.9
	cv := newCanvas(w, h)
	r := &artRNG{s: seed*2654435761 + 11}
	thick := 1.6 + density*4.2
	for x := 0.0; x < float64(w); {
		rad := r.rng(1.6, 2.6) + density*r.rng(0.5, 2.0)
		hgt := thick * r.rng(0.6, 1.1)
		cv.blob(x, float64(base)+hgt*0.45, rad, hgt*0.62, mossMid, mossLight, mossDeep)
		x += rad * r.rng(0.9, 1.5)
	}
	cv.hspan(0, w-1, base, mossDeep)
	for xx := 0; xx < w; xx++ {
		if r.next() < 0.1+density*0.25 {
			n := 1 + int(r.rng(0, 1+density*2.5))
			for k := 1; k <= n && k <= base; k++ {
				col := uint32(mossMid)
				if k == n {
					col = mossLight
				}
				cv.set(xx, base-k, col)
			}
		}
		if r.next() < 0.18 {
			if top := topOf(cv, xx, base); top >= 0 {
				col := uint32(mossLight)
				if r.next() < 0.5 {
					col = mossPale
				}
				cv.set(xx, top, col)
			}
		}
	}
	step := max(5, int(22-density*14))
	for xx := int(r.rng(3, 9)); xx < w-3; xx += step {
		top := topOf(cv, xx, base)
		if top < 0 || top+3 >= h {
			continue
		}
		switch int(r.rng(0, 4.99)) {
		case 0, 1:
			if r.next() < 0.6 { // a tuft more often than a wild flower: the planted ones are the stars
				cv.set(xx, top+1, mossLight)
				cv.set(xx-1, top+2, mossMid)
				cv.set(xx+1, top+2, mossLight)
				continue
			}
			p := petals[int(r.rng(0, 4.99))]
			cv.set(xx, top+1, mossDeep)
			cv.set(xx-1, top+2, p)
			cv.set(xx+1, top+2, p)
			cv.set(xx, top+3, p)
			cv.set(xx, top+2, 0xFFF3A0)
		case 2:
			// A small mushroom.
			cv.vspan(xx, top+1, top+2, 0xEBDDC3)
			cap := uint32(0xC4467A)
			if r.next() < 0.5 {
				cap = 0xD9855A
			}
			cv.hspan(xx-1, xx+1, top+3, cap)
		case 3:
			cv.line(float64(xx), float64(top), float64(xx)+2, math.Min(float64(h-1), float64(top+5)), mossDeep)
			cv.set(xx+1, top+2, mossLight)
			cv.set(xx+2, top+3, mossLight)
			cv.set(xx, top+1, mossLight)
		default:
			cv.set(xx, top+1, mossLight)
			cv.set(xx-1, top+2, mossMid)
			cv.set(xx+1, top+2, mossLight)
		}
	}
	// Tapered ends: over the last stretch the grass gets lower and patchier, down to the odd tuft.
	span := math.Min(float64(w)/3, 44)
	for xx := 0; xx < w; xx++ {
		d := math.Min(float64(xx), float64(w-1-xx))
		if d >= span {
			continue
		}
		u := d / span
		maxTop := base + int(math.Round(7*u))
		clump := float64(((xx/4)*2654435761+int(seed%997))%1000) / 1000
		if clump < 0 {
			clump = -clump
		}
		gap := clump > 0.2+0.8*u
		thin := gap && clump > 0.4+u
		for y := 0; y < h; y++ {
			if y > maxTop || (gap && y > base) || (thin && y == base) || (y < base && r.next() > u*0.8) {
				cv.clear(xx, y)
			}
		}
		if !gap && maxTop > base && !cv.solid(xx, maxTop) && cv.solid(xx, maxTop-1) && r.next() < 0.3 {
			cv.set(xx, maxTop, mossLight)
		}
	}
	// The flowers the Gremlets planted.
	for _, f := range flowers {
		drawFlower(cv, f, base)
	}
	cv.outline(0.8)
	return cv.image()
}

// GrassFlower is a planted flower in carpet coordinates.
type GrassFlower struct {
	X     int
	Kind  int
	Stage int // 0 sprout, 1 bud, 2 bloom
}

func drawFlower(cv *canvas, f GrassFlower, base int) {
	x := f.X
	if x < 2 || x >= cv.w-2 {
		return
	}
	top := topOf(cv, x, base)
	if top < 0 {
		top = base
	}
	p := petals[((f.Kind%len(petals))+len(petals))%len(petals)]
	switch f.Stage {
	case 0: // a sprout: two little leaves
		cv.set(x, top+1, mossDeep)
		cv.set(x-1, top+2, mossLight)
		cv.set(x+1, top+2, mossLight)
	case 1: // a bud on a stem
		cv.vspan(x, top+1, top+3, mossDeep)
		cv.set(x-1, top+2, mossLight)
		cv.set(x, top+4, p)
	default: // in bloom: a taller stem with a leaf and a five-petal flower
		cv.vspan(x, top+1, top+4, mossDeep)
		cv.set(x+1, top+2, mossLight)
		cv.set(x, top+5, 0xFFF3A0)
		cv.set(x-1, top+5, p)
		cv.set(x+1, top+5, p)
		cv.set(x, top+6, p)
		cv.set(x, top+4, p)
	}
}

func topOf(cv *canvas, x, from int) int {
	top := -1
	for y := from; y < cv.h; y++ {
		if cv.solid(x, y) {
			top = y
		}
	}
	return top
}

// GardenFlowers converts a garden's flowers to carpet coordinates for art pixel size px.
func GardenFlowers(g *sim.Garden, px float64) []GrassFlower {
	out := make([]GrassFlower, 0, len(g.Flowers))
	for _, f := range g.Flowers {
		out = append(out, GrassFlower{X: int(f.X / px), Kind: f.Kind, Stage: f.Stage()})
	}
	return out
}
