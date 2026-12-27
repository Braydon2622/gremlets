package render

import (
	"image"
	"testing"

	"gremlets/assets"
	"gremlets/internal/sim"
	"gremlets/internal/sprite"
)

func columnFill(img *image.NRGBA, x int) int {
	n := 0
	for y := 0; y < img.Rect.Dy(); y++ {
		if img.NRGBAAt(x, y).A > 0 {
			n++
		}
	}
	return n
}

func TestCarpetTapersAndIsGreen(t *testing.T) {
	img := Carpet(400, 99, []GrassFlower{{X: 200, Kind: 1, Stage: 2}})
	if img.Rect.Dx() != 400 || img.Rect.Dy() != GrassHeight {
		t.Fatalf("size %v", img.Rect)
	}
	ends := columnFill(img, 0) + columnFill(img, 1) + columnFill(img, 398) + columnFill(img, 399)
	mid := 0
	for x := 180; x < 184; x++ {
		mid += columnFill(img, x)
	}
	if ends >= mid/2 {
		t.Fatalf("ends should be much thinner than the middle: ends %d, middle %d", ends, mid)
	}
	green, total := 0, 0
	for i := 0; i < len(img.Pix); i += 4 {
		if img.Pix[i+3] == 0 {
			continue
		}
		total++
		r, g, b := int(img.Pix[i]), int(img.Pix[i+1]), int(img.Pix[i+2])
		if g > r && g > b {
			green++
		}
	}
	if total == 0 || float64(green)/float64(total) < 0.8 {
		t.Fatalf("grass should be mostly green: %d of %d", green, total)
	}
	// The baseline row (GrassBase from the bottom) is solid through the middle.
	row := GrassHeight - 1 - GrassBase
	for x := 60; x < 340; x++ {
		if img.NRGBAAt(x, row).A == 0 {
			t.Fatalf("hole in the baseline at %d", x)
		}
	}
}

func TestLayerRedrawsOnlyWhatChanged(t *testing.T) {
	all, err := sprite.LoadAll(assets.Species())
	if err != nil {
		t.Fatal(err)
	}
	scr := sim.Screen{Bounds: sim.Rect{MaxX: 800, MaxY: 600}, Work: sim.Rect{MaxX: 800, MaxY: 560}, Scale: 1}
	w := sim.New(1, 1)
	w.SetEnv(sim.Env{Screens: []sim.Screen{scr}})
	c := w.Add(all[0], &sim.Vec2{X: 400, Y: 560})
	for i := 0; i < 30; i++ {
		w.Step(1.0 / 30)
	}
	l := NewLayer(scr.Bounds)
	if d := l.Render(w, 0, false); d != image.Rect(0, 0, 800, 600) {
		t.Fatalf("first frame should be full, got %v", d)
	}
	if d := l.Render(w, 0, false); !d.Empty() {
		t.Fatalf("nothing changed, got %v", d)
	}
	// Premultiplied: no channel exceeds alpha; and something was drawn under the creature.
	r := c.Rect(1)
	drawn := false
	for y := int(r.MinY); y < int(r.MaxY); y++ {
		for x := int(r.MinX); x < int(r.MaxX); x++ {
			p := l.Pix[(y*l.W+x)*4:]
			if p[0] > p[3] || p[1] > p[3] || p[2] > p[3] {
				t.Fatalf("not premultiplied at %d,%d: %v", x, y, p[:4])
			}
			if p[3] > 0 {
				drawn = true
			}
		}
	}
	if !drawn {
		t.Fatal("the creature should be drawn")
	}
	c.Pos.X += 30
	d := l.Render(w, 0, false)
	if d.Empty() || d.Dx() > 200 || d.Dy() > 120 {
		t.Fatalf("a small move should dirty a small area, got %v", d)
	}
	if d := l.Render(w, 0, true); d.Empty() {
		t.Fatal("hiding should clear")
	}
	for _, b := range l.Pix {
		if b != 0 {
			t.Fatal("hidden layer should be empty")
		}
	}
}

func TestIcon(t *testing.T) {
	all, _ := sprite.LoadAll(assets.Species())
	ic := Icon(all[0].Sheet.Frames[0], 64)
	if ic.Rect.Dx() != 64 || columnFill(ic, 32) == 0 {
		t.Fatal("icon should have the creature in the middle")
	}
}
