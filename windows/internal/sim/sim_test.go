package sim

import (
	"math"
	"testing"

	"gremlets/assets"
	"gremlets/internal/sprite"
)

var species []*sprite.Species

func loadSpecies(t *testing.T) []*sprite.Species {
	t.Helper()
	if species == nil {
		all, err := sprite.LoadAll(assets.Species())
		if err != nil {
			t.Fatal(err)
		}
		species = all
	}
	return species
}

func byID(t *testing.T, id string) *sprite.Species {
	for _, s := range loadSpecies(t) {
		if s.ID == id {
			return s
		}
	}
	t.Fatalf("no species %s", id)
	return nil
}

var mainScreen = Screen{Bounds: Rect{0, 0, 1920, 1080}, Work: Rect{0, 0, 1920, 1032}, Scale: 1}

func TestSurfacesOcclusion(t *testing.T) {
	env := Env{Screens: []Screen{mainScreen}, Windows: []Window{
		{ID: 1, Rect: Rect{400, 300, 800, 700}},  // in front
		{ID: 2, Rect: Rect{200, 400, 1200, 900}}, // behind: its top edge at y=400 is covered from 400 to 800
		{ID: 3, Rect: Rect{0, 0, 1920, 1032}},    // maximised: no room above it
	}}
	ss := BuildSurfaces(env, 1)
	var w2 []Surface
	floor := 0
	for _, s := range ss {
		switch s.Owner {
		case 2:
			w2 = append(w2, s)
		case 3:
			t.Error("maximised window should not be a surface")
		case FloorOwner(0):
			floor++
			if s.Y != 1032 {
				t.Errorf("floor at %v", s.Y)
			}
		}
	}
	if floor != 1 {
		t.Fatalf("want one floor")
	}
	if len(w2) != 2 || w2[0].MinX != 200 || w2[0].MaxX != 400 || w2[1].MinX != 800 || w2[1].MaxX != 1200 {
		t.Fatalf("window 2 segments: %+v", w2)
	}
}

func TestSubtract(t *testing.T) {
	got := subtract([][2]float64{{0, 100}}, 20, 30)
	if len(got) != 2 || got[0] != [2]float64{0, 20} || got[1] != [2]float64{30, 100} {
		t.Fatal(got)
	}
	if got := subtract([][2]float64{{0, 100}}, -5, 200); len(got) != 0 {
		t.Fatal(got)
	}
	if got := subtract([][2]float64{{0, 100}}, 200, 300); len(got) != 1 {
		t.Fatal(got)
	}
}

func TestClassifyExe(t *testing.T) {
	cases := map[string]Pace{
		`C:\Users\x\AppData\Local\Programs\Microsoft VS Code\Code.exe`: PaceBusy,
		`C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe`:    PaceBusy,
		`WindowsTerminal.exe`:                   PaceBusy,
		`Spotify.exe`:                           PaceMusic,
		`C:\Program Files\VideoLAN\VLC\vlc.exe`: PaceWatching,
		`steam.exe`:                             PacePlay,
		`D:\SteamLibrary\steamapps\common\Some Game\game.exe`: PacePlay,
		`explorer.exe`: PaceNormal,
		``:             PaceNormal,
	}
	for exe, want := range cases {
		if got := ClassifyExe(exe, 3); got != want {
			t.Errorf("%q: got %v want %v", exe, got, want)
		}
	}
	if ClassifyExe("Code.exe", 900) != PaceAway {
		t.Error("idle should be away")
	}
}

func settle(w *World, secs float64) {
	for i := 0; i < int(secs*60); i++ {
		w.Step(1.0 / 60)
	}
}

func TestFallsToFloorAndRidesWindows(t *testing.T) {
	w := New(1, 1)
	win := Window{ID: 7, Rect: Rect{500, 500, 1100, 900}}
	w.SetEnv(Env{Screens: []Screen{mainScreen}, Windows: []Window{win}})
	c := w.Add(byID(t, "alpocco"), &Vec2{800, 200})
	// Keep it still once landed.
	for i := 0; i < 120 && c.Ground == 0; i++ {
		w.Step(1.0 / 60)
	}
	if c.Ground != 7 || c.Pos.Y != 500 {
		t.Fatalf("should land on the window top, ground=%d pos=%v", c.Ground, c.Pos)
	}
	c.set(ActIdle, 100)
	x0 := c.Pos.X
	win.Rect = win.Rect.Offset(Vec2{120, 40})
	w.SetEnv(Env{Screens: []Screen{mainScreen}, Windows: []Window{win}})
	w.Step(1.0 / 60)
	if c.Ground != 7 || math.Abs(c.Pos.X-(x0+120)) > 0.01 || c.Pos.Y != 540 {
		t.Fatalf("should ride the window: ground=%d pos=%v", c.Ground, c.Pos)
	}
	// The window closes: it falls to the floor.
	w.SetEnv(Env{Screens: []Screen{mainScreen}})
	settle(w, 2)
	if !IsFloor(c.Ground) || c.Pos.Y != 1032 {
		t.Fatalf("should fall to the floor: ground=%d pos=%v act=%v", c.Ground, c.Pos, c.Act)
	}
}

func TestJumpVelocityReachesTarget(t *testing.T) {
	w := New(1, 1)
	w.SetEnv(Env{Screens: []Screen{mainScreen}})
	c := w.Add(byID(t, "alpocco"), &Vec2{300, 1032})
	c.Ground = FloorOwner(0)
	v := w.jumpVelocity(c, 520, 760)
	p := c.Pos
	maxUp := p.Y
	dt := 1.0 / 2000
	for i := 0; i < 20000; i++ {
		v.Y += w.Gravity * dt
		p = p.Add(v.Mul(dt))
		maxUp = math.Min(maxUp, p.Y)
		if v.Y > 0 && p.Y >= 760 {
			break
		}
	}
	if math.Abs(p.X-520) > 3 || maxUp > 760-30 {
		t.Fatalf("landed at %v, apex %v", p, maxUp)
	}
}

func TestDragAndThrow(t *testing.T) {
	w := New(1, 2)
	w.SetEnv(Env{Screens: []Screen{mainScreen}})
	c := w.Add(byID(t, "calicat"), &Vec2{900, 1032})
	settle(w, 1)
	c.set(ActIdle, 100)
	grab := c.Pos.Add(Vec2{0, -c.Size(1).Y * 0.35})
	if w.HitTest(grab) != c {
		t.Fatal("should hit its body")
	}
	if w.HitTest(Vec2{c.Pos.X, c.Pos.Y - c.Size(1).Y - 30}) != nil {
		t.Fatal("above its head is empty")
	}
	if !w.Grab(grab) || c.Act != ActDragged {
		t.Fatal("grab")
	}
	p := grab
	for i := 0; i < 10; i++ {
		p = p.Add(Vec2{12, -20})
		w.DragTo(p)
		w.Step(1.0 / 60)
	}
	w.Release(p)
	if c.Act != ActAirborne || c.Vel.X <= 0 || c.Vel.Y >= 0 {
		t.Fatalf("should be thrown up and right: %v %v", c.Act, c.Vel)
	}
	settle(w, 3)
	if !c.IsGrounded() || !c.Pos.Finite() || c.Pos.X > 1920 || c.Pos.X < 0 {
		t.Fatalf("should land on screen: %v", c.Pos)
	}
}

func TestPetting(t *testing.T) {
	w := New(1, 3)
	w.SetEnv(Env{Screens: []Screen{mainScreen}})
	c := w.Add(byID(t, "mossfawn"), &Vec2{700, 1032})
	settle(w, 1)
	c.set(ActIdle, 100)
	body := c.Pos.Add(Vec2{0, -c.Size(1).Y * 0.35})
	for i := 0; i < 40 && c.Act != ActPet; i++ {
		p := body.Add(Vec2{math.Sin(float64(i)*0.9) * 14, 0})
		w.SetCursor(&p)
		w.Step(1.0 / 30)
	}
	if c.Act != ActPet {
		t.Fatalf("rubbing should pet, act=%v", c.Act)
	}
	hearts := 0
	for _, p := range w.Particles {
		if p.Kind == "heart" {
			hearts++
		}
	}
	if hearts == 0 {
		t.Fatal("petting should show hearts")
	}
}

func TestClaudeWorkerAndCelebration(t *testing.T) {
	w := New(1, 4)
	w.SetEnv(Env{Screens: []Screen{mainScreen}})
	a := w.Add(byID(t, "kindlet"), &Vec2{300, 1032})
	b := w.Add(byID(t, "calicat"), &Vec2{600, 1032})
	settle(w, 2)
	cur := Vec2{900, 600}
	w.SetCursor(&cur)
	w.SetClaude(true, 0)
	settle(w, 20)
	wk := w.Worker()
	if wk == nil || wk.Act != ActWork {
		t.Fatalf("someone should be working, worker=%v", wk)
	}
	if math.Abs(wk.Pos.X-cur.X) > 220 {
		t.Fatalf("worker should be near the cursor, at %v", wk.Pos)
	}
	w.SetClaude(false, 0)
	w.Step(1.0 / 60)
	if wk.Act != ActDance || w.Worker() != nil {
		t.Fatalf("worker should celebrate, act=%v", wk.Act)
	}
	_, _ = a, b
}

func TestAwayNapsAndWakes(t *testing.T) {
	w := New(1, 5)
	w.SetEnv(Env{Screens: []Screen{mainScreen}})
	for i := 0; i < 3; i++ {
		w.Add(loadSpecies(t)[i], &Vec2{float64(300 + i*400), 1032})
	}
	settle(w, 2)
	w.Pace = PaceAway
	w.SetAway(true)
	settle(w, 40)
	for _, c := range w.Creatures {
		if c.Act != ActSleep && c.Act != ActYawn {
			t.Errorf("%s should be asleep while you're away, is %v", c.Species.ID, c.Act)
		}
	}
	w.Pace = PaceNormal
	w.SetAway(false)
	settle(w, 3)
	for _, c := range w.Creatures {
		if c.Act == ActSleep {
			t.Errorf("%s should wake when you're back", c.Species.ID)
		}
	}
}

func TestTendingGrowsTheGarden(t *testing.T) {
	w := New(1, 6)
	w.SetEnv(Env{Screens: []Screen{mainScreen}})
	c := w.Add(byID(t, "alpocco"), &Vec2{900, 1032})
	settle(w, 1)
	g := w.Gardens[0]
	before, n := g.Version, len(g.Flowers)
	for i := 0; i < 12; i++ {
		if c.Act != ActTend && c.IsGrounded() {
			if !w.startTend(c) {
				t.Fatal("should find a job on the floor")
			}
		}
		settle(w, 6)
	}
	if g.Version == before && len(g.Flowers) == n {
		t.Fatal("a dozen garden jobs should change the garden")
	}
	for _, f := range g.Flowers {
		if f.Growth < 0 || f.Growth > 1 {
			t.Fatalf("growth out of range: %v", f.Growth)
		}
	}
}

// TestSoak runs eight Gremlets for ten simulated minutes over two monitors with sliding and closing windows, a
// wandering pointer, drags and every pace. Nobody may leave the screens or turn into NaN.
func TestSoak(t *testing.T) {
	w := New(1.25, 42)
	left := Screen{Bounds: Rect{-1600, 100, 0, 1000}, Work: Rect{-1600, 100, 0, 1000}, Scale: 1}
	screens := []Screen{mainScreen, left}
	wins := []Window{{ID: 11, Rect: Rect{300, 400, 900, 800}}, {ID: 12, Rect: Rect{-1200, 500, -500, 900}}, {ID: 13, Rect: Rect{1000, 300, 1700, 700}}}
	w.SetEnv(Env{Screens: screens, Windows: wins})
	all := loadSpecies(t)
	for i := 0; i < 8; i++ {
		w.Add(all[(i*7)%len(all)], nil)
	}
	seen := map[Activity]bool{}
	paces := []Pace{PaceNormal, PaceBusy, PaceMusic, PaceWatching, PacePlay}
	dt := 1.0 / 30
	for i := 0; i < int(600/dt); i++ {
		tm := float64(i) * dt
		w.Pace = paces[int(tm/60)%len(paces)]
		if i%3 == 0 {
			wins[0].Rect = wins[0].Rect.Offset(Vec2{math.Sin(tm*0.3) * 3, math.Cos(tm*0.2) * 2})
			if int(tm)%90 == 45 {
				wins = []Window{wins[0], wins[1]}
			} else if len(wins) == 2 && int(tm)%90 == 60 {
				wins = append(wins, Window{ID: 14, Rect: Rect{1100, 350, 1600, 750}})
			}
			w.SetEnv(Env{Screens: screens, Windows: wins})
		}
		cur := Vec2{960 + math.Sin(tm*0.7)*900, 600 + math.Cos(tm*0.5)*400}
		w.SetCursor(&cur)
		w.SetClaude(int(tm)%120 < 40, w.ScreenOf(cur))
		if i%900 == 450 {
			c := w.Creatures[i%len(w.Creatures)]
			p := c.Pos.Add(Vec2{0, -c.Size(w.U).Y * 0.4})
			if w.Grab(p) {
				seen[w.dragging.Act] = true
				w.DragTo(p.Add(Vec2{40, -200}))
				w.Step(dt)
				w.Release(p.Add(Vec2{60, -260}))
			}
		}
		w.Step(dt)
		for _, c := range w.Creatures {
			seen[c.Act] = true
			if !c.Pos.Finite() || !c.Vel.Finite() {
				t.Fatalf("%s went NaN at %.1fs", c.Species.ID, tm)
			}
			if w.ScreenOf(c.Pos) < 0 || screenAt(screens, Vec2{c.Pos.X, c.Pos.Y - 1}) < 0 {
				t.Fatalf("%s left the screens at %.1fs: %v (%v)", c.Species.ID, tm, c.Pos, c.Act)
			}
		}
	}
	for _, a := range []Activity{ActIdle, ActWalk, ActAirborne, ActLand, ActSleep, ActTend, ActWork, ActDance, ActDragged} {
		if !seen[a] {
			t.Errorf("never saw %v", a)
		}
	}
}
