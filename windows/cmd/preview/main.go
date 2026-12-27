// Command preview runs the Gremlets simulation against a fake 1920×1080 Windows desktop (a taskbar and two
// windows) and writes PNG snapshots, so the look can be checked without Windows.
//
//	go run ./cmd/preview -out preview
package main

import (
	"flag"
	"fmt"
	"image"
	"image/color"
	"image/png"
	"math"
	"os"
	"path/filepath"

	"gremlets/assets"
	"gremlets/internal/render"
	"gremlets/internal/sim"
	"gremlets/internal/sprite"
)

func main() {
	out := flag.String("out", "preview", "folder for the PNGs")
	flag.Parse()
	if err := run(*out); err != nil {
		fmt.Fprintln(os.Stderr, "preview:", err)
		os.Exit(1)
	}
}

const (
	sw, sh  = 1920, 1080
	taskbar = 48
)

func run(dir string) error {
	all, err := sprite.LoadAll(assets.Species())
	if err != nil {
		return err
	}
	byID := map[string]*sprite.Species{}
	for _, s := range all {
		byID[s.ID] = s
	}
	w := sim.New(1, 7)
	screen := sim.Screen{Bounds: sim.Rect{MaxX: sw, MaxY: sh}, Work: sim.Rect{MaxX: sw, MaxY: sh - taskbar}, Scale: 1}
	winA := sim.Window{ID: 101, Rect: sim.Rect{MinX: 180, MinY: 430, MaxX: 860, MaxY: 900}}
	winB := sim.Window{ID: 102, Rect: sim.Rect{MinX: 700, MinY: 260, MaxX: 1480, MaxY: 780}}
	env := func() sim.Env { return sim.Env{Screens: []sim.Screen{screen}, Windows: []sim.Window{winA, winB}} }
	w.SetEnv(env())

	cast := []struct {
		id string
		at sim.Vec2
	}{
		{"alpocco", sim.Vec2{X: 420, Y: 300}}, {"kindlet", sim.Vec2{X: 1100, Y: 150}}, {"calicat", sim.Vec2{X: 1300, Y: 700}},
		{"mossfawn", sim.Vec2{X: 300, Y: 800}}, {"bubbit", sim.Vec2{X: 1650, Y: 600}}, {"shibun", sim.Vec2{X: 950, Y: 900}},
	}
	for _, c := range cast {
		sp := byID[c.id]
		if sp == nil {
			sp = all[0]
		}
		at := c.at
		w.Add(sp, &at)
	}
	cursor := sim.Vec2{X: 1240, Y: 860}
	layer := render.NewLayer(screen.Bounds)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return err
	}

	const hz = 30.0
	dt := 1 / hz
	shots := map[int]string{int(6 * hz): "scene-1.png", int(14 * hz): "scene-2.png", int(17.6 * hz): "scene-3.png"}
	for i := 0; i <= int(17.6*hz); i++ {
		t := float64(i) * dt
		// Window B slides right (riders ride along), then window A closes (riders fall).
		if t > 6.2 && t < 8 {
			winB.Rect = winB.Rect.Offset(sim.Vec2{X: 4})
			w.SetEnv(env())
		}
		if t > 9 && winA.ID != 0 {
			winA = sim.Window{}
			w.SetEnv(sim.Env{Screens: []sim.Screen{screen}, Windows: []sim.Window{winB}})
		}
		// Claude works from 9 s to 15.5 s; then the worker celebrates.
		w.SetClaude(t > 9 && t < 15.5, 0)
		// The pointer rubs back and forth over whoever stands nearest, now and then.
		cur := cursor
		if t > 12 && t < 14 {
			if c := nearest(w, cursor); c != nil {
				cur = c.Pos.Add(sim.Vec2{X: math.Sin(t*14) * 14, Y: -c.Size(1).Y * 0.45})
			}
		}
		w.SetCursor(&cur)
		if t > 15.5 {
			w.Pace = sim.PaceMusic
		}
		w.Step(dt)
		if name, ok := shots[i]; ok {
			layer.Render(w, 0, false)
			bg := desktop(winA, winB)
			layer.Over(bg)
			drawCursor(bg, cur)
			if err := save(filepath.Join(dir, name), bg); err != nil {
				return err
			}
			if name == "scene-2.png" {
				if err := save(filepath.Join(dir, "scene-2-zoom.png"), zoom(bg, w)); err != nil {
					return err
				}
			}
			fmt.Printf("%s at %.1fs:", name, t)
			for _, c := range w.Creatures {
				fmt.Printf(" %s=%s", c.Species.ID, c.Act)
			}
			fmt.Println()
		}
	}
	return nil
}

func nearest(w *sim.World, p sim.Vec2) *sim.Creature {
	var best *sim.Creature
	bd := math.Inf(1)
	for _, c := range w.Creatures {
		if c == w.Worker() {
			continue
		}
		if d := c.Pos.Sub(p).Len(); d < bd && c.IsGrounded() {
			best, bd = c, d
		}
	}
	return best
}

// desktop paints a soft wallpaper, the two windows and a taskbar.
func desktop(a, b sim.Window) *image.RGBA {
	img := image.NewRGBA(image.Rect(0, 0, sw, sh))
	for y := 0; y < sh; y++ {
		t := float64(y) / sh
		col := color.RGBA{uint8(70 + 60*t), uint8(110 + 70*t), uint8(170 + 40*t), 255}
		for x := 0; x < sw; x++ {
			img.SetRGBA(x, y, col)
		}
	}
	for _, win := range []sim.Window{b, a} { // back to front
		if win.ID == 0 {
			continue
		}
		r := image.Rect(int(win.Rect.MinX), int(win.Rect.MinY), int(win.Rect.MaxX), int(win.Rect.MaxY))
		fill(img, r.Add(image.Pt(6, 8)), color.RGBA{30, 40, 60, 255})
		fill(img, r, color.RGBA{246, 246, 248, 255})
		fill(img, image.Rect(r.Min.X, r.Min.Y, r.Max.X, r.Min.Y+32), color.RGBA{228, 230, 236, 255})
		for i, c := range []color.RGBA{{196, 43, 28, 255}, {120, 120, 130, 255}, {120, 120, 130, 255}} {
			x := r.Max.X - 30 - i*44
			fill(img, image.Rect(x, r.Min.Y+15, x+12, r.Min.Y+17), c)
		}
		for i := 0; i < 8; i++ {
			y := r.Min.Y + 60 + i*26
			if y+10 > r.Max.Y {
				break
			}
			fill(img, image.Rect(r.Min.X+30, y, r.Min.X+30+(r.Dx()-80)*(5+i%3)/8, y+10), color.RGBA{214, 218, 226, 255})
		}
	}
	fill(img, image.Rect(0, sh-taskbar, sw, sh), color.RGBA{32, 34, 42, 255})
	for i := 0; i < 7; i++ {
		x := sw/2 - 7*28 + i*56
		fill(img, image.Rect(x+8, sh-taskbar+10, x+36, sh-10), color.RGBA{80 + uint8(i*15), 120, 190 - uint8(i*10), 255})
	}
	return img
}

func fill(img *image.RGBA, r image.Rectangle, c color.RGBA) {
	r = r.Intersect(img.Rect)
	for y := r.Min.Y; y < r.Max.Y; y++ {
		for x := r.Min.X; x < r.Max.X; x++ {
			img.SetRGBA(x, y, c)
		}
	}
}

func drawCursor(img *image.RGBA, p sim.Vec2) {
	x0, y0 := int(p.X), int(p.Y)
	for y := 0; y < 18; y++ {
		for x := 0; x <= y*2/3; x++ {
			c := color.RGBA{255, 255, 255, 255}
			if x == 0 || x == y*2/3 || y == 17 {
				c = color.RGBA{0, 0, 0, 255}
			}
			if image.Pt(x0+x, y0+y).In(img.Rect) {
				img.SetRGBA(x0+x, y0+y, c)
			}
		}
	}
}

// zoom crops a 480×270 area around the worker (or the floor) and scales it 2×.
func zoom(src *image.RGBA, w *sim.World) *image.RGBA {
	cx, cy := 960, 900
	if c := w.Worker(); c != nil {
		cx, cy = int(c.Pos.X), int(c.Pos.Y)-80
	}
	r := image.Rect(cx-240, cy-135, cx+240, cy+135)
	if r.Max.Y > sh {
		r = r.Sub(image.Pt(0, r.Max.Y-sh))
	}
	if r.Min.X < 0 {
		r = r.Add(image.Pt(-r.Min.X, 0))
	}
	if r.Max.X > sw {
		r = r.Sub(image.Pt(r.Max.X-sw, 0))
	}
	out := image.NewRGBA(image.Rect(0, 0, r.Dx()*2, r.Dy()*2))
	for y := 0; y < out.Rect.Dy(); y++ {
		for x := 0; x < out.Rect.Dx(); x++ {
			out.SetRGBA(x, y, src.RGBAAt(r.Min.X+x/2, r.Min.Y+y/2))
		}
	}
	return out
}

func save(path string, img image.Image) error {
	f, err := os.Create(path)
	if err != nil {
		return err
	}
	if err := png.Encode(f, img); err != nil {
		f.Close()
		return err
	}
	return f.Close()
}
