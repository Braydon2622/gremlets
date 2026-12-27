// Package render draws the Gremlets' world into a premultiplied BGRA buffer, the format UpdateLayeredWindow takes.
// It has no platform code, so the same drawing can be written to PNGs on any machine.
package render

import (
	"image"
	"image/color"
	"math"
)

// canvas is a tiny pixel-art canvas with y pointing up (row 0 at the bottom), like the Mac app's PixelCanvas.
type canvas struct {
	w, h int
	px   []uint32 // 0 = empty, else 0xFF000000 | rgb
}

func newCanvas(w, h int) *canvas { return &canvas{w: w, h: h, px: make([]uint32, w*h)} }

func (c *canvas) set(x, y int, rgb uint32) {
	if x < 0 || x >= c.w || y < 0 || y >= c.h {
		return
	}
	c.px[(c.h-1-y)*c.w+x] = 0xFF000000 | rgb
}

func (c *canvas) clear(x, y int) {
	if x < 0 || x >= c.w || y < 0 || y >= c.h {
		return
	}
	c.px[(c.h-1-y)*c.w+x] = 0
}

func (c *canvas) get(x, y int) (uint32, bool) {
	if x < 0 || x >= c.w || y < 0 || y >= c.h {
		return 0, false
	}
	v := c.px[(c.h-1-y)*c.w+x]
	return v & 0xFFFFFF, v != 0
}

func (c *canvas) solid(x, y int) bool { _, ok := c.get(x, y); return ok }

func (c *canvas) hspan(x0, x1, y int, rgb uint32) {
	for x := x0; x <= x1; x++ {
		c.set(x, y, rgb)
	}
}

func (c *canvas) vspan(x, y0, y1 int, rgb uint32) {
	for y := y0; y <= y1; y++ {
		c.set(x, y, rgb)
	}
}

// blob is a filled ellipse with a light upper-left and a shaded underside.
func (c *canvas) blob(cx, cy, rx, ry float64, base, light, shade uint32) {
	x0, x1 := int(cx-rx-1), int(cx+rx+1)
	y0, y1 := int(cy-ry-1), int(cy+ry+1)
	for y := y0; y <= y1; y++ {
		for x := x0; x <= x1; x++ {
			dx := (float64(x) + 0.5 - cx) / rx
			dy := (float64(y) + 0.5 - cy) / ry
			if dx*dx+dy*dy > 1 {
				continue
			}
			col := base
			if light != 0 && dx*-0.6+dy*0.8 > 0.45 {
				col = light
			}
			if shade != 0 && (dy < -0.45 || dx*0.5+dy*-0.85 > 0.62) {
				col = shade
			}
			c.set(x, y, col)
		}
	}
}

func (c *canvas) line(x0, y0, x1, y1 float64, rgb uint32) {
	n := int(math.Max(1, math.Max(math.Abs(x1-x0), math.Abs(y1-y0))))
	for i := 0; i <= n; i++ {
		t := float64(i) / float64(n)
		c.set(int(math.Round(x0+(x1-x0)*t)), int(math.Round(y0+(y1-y0)*t)), rgb)
	}
}

// outline darkens every pixel on the edge of the drawing.
func (c *canvas) outline(f float64) {
	out := make([]uint32, len(c.px))
	copy(out, c.px)
	for y := 0; y < c.h; y++ {
		for x := 0; x < c.w; x++ {
			v, ok := c.get(x, y)
			if !ok {
				continue
			}
			if !c.solid(x-1, y) || !c.solid(x+1, y) || !c.solid(x, y-1) || !c.solid(x, y+1) {
				out[(c.h-1-y)*c.w+x] = 0xFF000000 | darken(v, f)
			}
		}
	}
	c.px = out
}

func darken(c uint32, f float64) uint32 {
	r := float64(c>>16&0xFF) * f
	g := float64(c>>8&0xFF) * f
	b := math.Min(255, float64(c&0xFF)*(f+(1-f)*0.25))
	return uint32(r)<<16 | uint32(g)<<8 | uint32(b)
}

// image converts to an NRGBA image (y down).
func (c *canvas) image() *image.NRGBA {
	img := image.NewNRGBA(image.Rect(0, 0, c.w, c.h))
	for i, v := range c.px {
		if v == 0 {
			continue
		}
		img.Pix[i*4+0] = uint8(v >> 16)
		img.Pix[i*4+1] = uint8(v >> 8)
		img.Pix[i*4+2] = uint8(v)
		img.Pix[i*4+3] = 255
	}
	return img
}

// artRNG is the same little LCG the Mac art uses, so seeds give the same kind of variety.
type artRNG struct{ s uint64 }

func (r *artRNG) next() float64 {
	r.s = r.s*6364136223846793005 + 1442695040888963407
	return float64(r.s>>11) / float64(uint64(1)<<53)
}

func (r *artRNG) rng(a, b float64) float64 { return a + (b-a)*r.next() }

// fromRows builds a small sprite from text rows; each rune maps to a colour in pal ('.' is empty).
func fromRows(rows []string, pal map[rune]color.NRGBA) *image.NRGBA {
	h := len(rows)
	w := 0
	for _, r := range rows {
		if len(r) > w {
			w = len(r)
		}
	}
	img := image.NewNRGBA(image.Rect(0, 0, w, h))
	for y, row := range rows {
		for x, ch := range row {
			if col, ok := pal[ch]; ok {
				img.SetNRGBA(x, y, col)
			}
		}
	}
	return img
}
