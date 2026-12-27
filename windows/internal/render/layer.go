package render

import (
	"image"
	"image/color"
	"math"

	"gremlets/internal/sim"
)

// Layer is the overlay picture for one screen: a premultiplied BGRA buffer the size of the monitor.
// Render redraws only the part that changed and reports it, so the platform can push just that rectangle.
type Layer struct {
	Origin image.Point // top-left of the monitor in desktop pixels
	W, H   int
	Pix    []byte // BGRA, premultiplied, stride W*4

	prev      []item
	grass     *image.NRGBA
	grassKey  [4]int
	firstDone bool
}

type item struct {
	img   *image.NRGBA
	at    image.Point // top-left, local pixels
	scale int
	flip  bool
	alpha uint8
}

func (it item) rect() image.Rectangle {
	b := it.img.Bounds()
	return image.Rect(it.at.X, it.at.Y, it.at.X+b.Dx()*it.scale, it.at.Y+b.Dy()*it.scale)
}

// NewLayer makes a transparent layer for a monitor.
func NewLayer(bounds sim.Rect) *Layer {
	w, h := int(bounds.W()), int(bounds.H())
	return &Layer{Origin: image.Pt(int(bounds.MinX), int(bounds.MinY)), W: w, H: h, Pix: make([]byte, w*h*4)}
}

// ArtPixel is the size of one art pixel at DPI scale u (the grass and the props use the Gremlets' 3×).
func ArtPixel(u float64) int { return max(1, int(math.Round(3*u))) }

// Render draws screen `si` of the world. It returns the changed rectangle in local pixels (empty if nothing
// changed). hidden=true draws nothing (everything is cleared).
func (l *Layer) Render(w *sim.World, si int, hidden bool) image.Rectangle {
	var items []item
	if !hidden && si >= 0 && si < len(w.Env.Screens) {
		items = l.items(w, si)
	}
	dirty := image.Rectangle{}
	if !l.firstDone {
		dirty = image.Rect(0, 0, l.W, l.H)
		l.firstDone = true
	} else {
		// Everything in the old list that isn't in the new one, and the other way round.
		count := map[item]int{}
		for _, it := range l.prev {
			count[it]++
		}
		for _, it := range items {
			count[it]--
		}
		for it, n := range count {
			if n != 0 {
				dirty = dirty.Union(it.rect())
			}
		}
	}
	bounds := image.Rect(0, 0, l.W, l.H)
	dirty = dirty.Intersect(bounds)
	l.prev = items
	if dirty.Empty() {
		return image.Rectangle{}
	}
	// Clear, then redraw whatever touches the dirty rectangle.
	for y := dirty.Min.Y; y < dirty.Max.Y; y++ {
		row := l.Pix[(y*l.W+dirty.Min.X)*4 : (y*l.W+dirty.Max.X)*4]
		clear(row)
	}
	for _, it := range items {
		if r := it.rect().Intersect(dirty); !r.Empty() {
			l.blit(it, r)
		}
	}
	return dirty
}

func (l *Layer) items(w *sim.World, si int) []item {
	scr := w.Env.Screens[si]
	px := ArtPixel(w.U)
	o := l.Origin
	var out []item
	local := func(p sim.Vec2) image.Point { return image.Pt(int(math.Round(p.X))-o.X, int(math.Round(p.Y))-o.Y) }

	// The grass along the floor.
	if si < len(w.Gardens) {
		g := w.Gardens[si]
		length := int(math.Ceil(scr.Work.W() / float64(px)))
		key := [4]int{length, px, g.Version, int(g.Seed % 100000)}
		if l.grass == nil || key != l.grassKey {
			l.grass = Carpet(length, g.Seed, GardenFlowers(g, float64(px)))
			l.grassKey = key
		}
		floor := local(sim.Vec2{X: scr.Work.MinX, Y: scr.Work.MaxY})
		out = append(out, item{img: l.grass, at: image.Pt(floor.X, floor.Y-(GrassHeight-GrassBase)*px), scale: px, alpha: 255})
	}

	view := image.Rect(0, 0, l.W, l.H)
	for _, c := range w.Creatures {
		r := c.Rect(w.U)
		at := local(sim.Vec2{X: r.MinX, Y: r.MinY})
		sheet := c.Species.Sheet
		it := item{img: sheet.Frames[c.Frame()], at: at, scale: c.PixelSize(w.U), flip: c.Facing < 0, alpha: 255}
		if !it.rect().Overlaps(view) {
			continue
		}
		sz := c.Size(w.U)
		feet := local(c.Pos)
		// Props behind or in front of it.
		switch {
		case c.Act == sim.ActWork:
			lap := propLaptop[int(w.Clock/0.35)%2]
			lw := lap.Bounds().Dx() * px
			x := feet.X + int(c.Facing*sz.X*0.18)
			if c.Facing < 0 {
				x -= lw
			}
			out = append(out, it)
			out = append(out, item{img: lap, at: image.Pt(x, feet.Y-lap.Bounds().Dy()*px), scale: px, flip: c.Facing < 0, alpha: 255})
			continue
		case c.TendMode() == "water":
			cw := propCan.Bounds().Dx() * px
			x := feet.X + int(c.Facing*sz.X*0.12)
			if c.Facing < 0 {
				x -= cw
			}
			out = append(out, it)
			out = append(out, item{img: propCan, at: image.Pt(x, feet.Y-int(sz.Y*0.42)), scale: px, flip: c.Facing < 0, alpha: 255})
			continue
		}
		out = append(out, it)
	}

	small := max(1, px*2/3)
	for _, p := range w.Particles {
		img := particleIcon(p.Kind)
		if img == nil {
			continue
		}
		s := small
		if p.Kind == "heart" || p.Kind == "bang" || p.Kind == "spark" || p.Kind == "note" || p.Kind == "z" {
			s = px
		}
		a := 1.0
		if t := p.Age / p.Life; t > 0.6 {
			a = (1 - t) / 0.4
		}
		b := img.Bounds()
		c := local(p.Pos)
		it := item{img: img, at: image.Pt(c.X-b.Dx()*s/2, c.Y-b.Dy()*s/2), scale: s, alpha: [5]uint8{0, 64, 128, 192, 255}[int(math.Round(a*4))]}
		if it.alpha > 0 && it.rect().Overlaps(view) {
			out = append(out, it)
		}
	}
	return out
}

func (l *Layer) blit(it item, clip image.Rectangle) {
	src := it.img
	sw := src.Bounds().Dx()
	for y := clip.Min.Y; y < clip.Max.Y; y++ {
		sy := (y - it.at.Y) / it.scale
		srow := src.Pix[sy*src.Stride:]
		drow := l.Pix[y*l.W*4:]
		for x := clip.Min.X; x < clip.Max.X; x++ {
			sx := (x - it.at.X) / it.scale
			if it.flip {
				sx = sw - 1 - sx
			}
			s := srow[sx*4 : sx*4+4]
			a := uint32(s[3]) * uint32(it.alpha) / 255
			if a == 0 {
				continue
			}
			d := drow[x*4 : x*4+4]
			r, g, b := uint32(s[0])*a/255, uint32(s[1])*a/255, uint32(s[2])*a/255
			if a == 255 {
				d[0], d[1], d[2], d[3] = uint8(b), uint8(g), uint8(r), 255
				continue
			}
			k := 255 - a
			d[0] = uint8(b + uint32(d[0])*k/255)
			d[1] = uint8(g + uint32(d[1])*k/255)
			d[2] = uint8(r + uint32(d[2])*k/255)
			d[3] = uint8(a + uint32(d[3])*k/255)
		}
	}
}

// Over composites the layer onto an opaque background image of the same size (for previews).
func (l *Layer) Over(bg *image.RGBA) {
	for y := 0; y < l.H && y < bg.Rect.Dy(); y++ {
		for x := 0; x < l.W && x < bg.Rect.Dx(); x++ {
			s := l.Pix[(y*l.W+x)*4:]
			a := uint32(s[3])
			if a == 0 {
				continue
			}
			i := bg.PixOffset(x+bg.Rect.Min.X, y+bg.Rect.Min.Y)
			d := bg.Pix[i : i+4]
			k := 255 - a
			d[0] = uint8(uint32(s[2]) + uint32(d[0])*k/255)
			d[1] = uint8(uint32(s[1]) + uint32(d[1])*k/255)
			d[2] = uint8(uint32(s[0]) + uint32(d[2])*k/255)
			d[3] = 255
		}
	}
}

// Icon draws a species' first idle frame centred on a size×size transparent image (for the app icon and tray).
func Icon(frame *image.NRGBA, size int) *image.NRGBA {
	out := image.NewNRGBA(image.Rect(0, 0, size, size))
	b := frame.Bounds()
	// Crop to the opaque pixels, then scale by the largest whole number that fits.
	minX, minY, maxX, maxY := b.Max.X, b.Max.Y, b.Min.X, b.Min.Y
	for y := b.Min.Y; y < b.Max.Y; y++ {
		for x := b.Min.X; x < b.Max.X; x++ {
			if frame.NRGBAAt(x, y).A > 0 {
				minX, minY = min(minX, x), min(minY, y)
				maxX, maxY = max(maxX, x+1), max(maxY, y+1)
			}
		}
	}
	if maxX <= minX {
		return out
	}
	cw, ch := maxX-minX, maxY-minY
	s := max(1, min(size/cw, size/ch))
	ox, oy := (size-cw*s)/2, (size-ch*s)/2
	for y := 0; y < ch*s; y++ {
		for x := 0; x < cw*s; x++ {
			c := frame.NRGBAAt(minX+x/s, minY+y/s)
			if c.A > 0 {
				out.SetNRGBA(ox+x, oy+y, color.NRGBA{c.R, c.G, c.B, c.A})
			}
		}
	}
	return out
}
