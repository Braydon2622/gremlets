package sim

import (
	"fmt"
	"math"
)

// Flower is something the Gremlets planted in the grass. Growth goes 0 (seed) to 1 (in bloom) and never back.
type Flower struct {
	X      float64 // pixels from the work area's left edge
	Kind   int
	Growth float64
}

// Stage is the drawn stage: 0 sprout, 1 bud, 2 bloom.
func (f Flower) Stage() int {
	switch {
	case f.Growth >= 1:
		return 2
	case f.Growth >= 0.45:
		return 1
	}
	return 0
}

// Garden is the grass strip along the bottom of one screen's work area.
type Garden struct {
	Key     string // which screen (its work rect), so a garden survives an unrelated display change
	Seed    uint64
	Flowers []Flower
	// Version changes whenever the drawing would change.
	Version int
}

// MaxFlowers is how many planted flowers one strip holds.
const MaxFlowers = 18

func gardenKey(s Screen) string {
	return fmt.Sprintf("%.0f,%.0f,%.0f,%.0f", s.Work.MinX, s.Work.MinY, s.Work.W(), s.Work.H())
}

func (w *World) syncGardens() {
	old := map[string]*Garden{}
	for _, g := range w.Gardens {
		old[g.Key] = g
	}
	gs := make([]*Garden, len(w.Env.Screens))
	for i, s := range w.Env.Screens {
		k := gardenKey(s)
		if g, ok := old[k]; ok {
			gs[i] = g
			continue
		}
		g := &Garden{Key: k, Seed: uint64(1469598103934665603) ^ uint64(int64(s.Work.MinX)*31+int64(s.Work.W()))}
		// A few flowers already up, so the strip is never bare.
		n := 4 + int(s.Work.W()/600)
		for j := 0; j < n; j++ {
			g.Flowers = append(g.Flowers, Flower{X: 60*w.U + w.rng.Float64()*math.Max(1, s.Work.W()-120*w.U), Kind: w.rng.Intn(5), Growth: math.Min(1, 0.3+w.rng.Float64()*0.9)})
		}
		gs[i] = g
	}
	w.Gardens = gs
}

// pickTend chooses a gardening job on the creature's own floor: water a flower that's still growing, plant a new
// one, or give the grass a trim.
func (w *World) pickTend(c *Creature) *tendTask {
	if !IsFloor(c.Ground) {
		return nil
	}
	si := int(-1 - c.Ground)
	if si < 0 || si >= len(w.Gardens) || si >= len(w.Env.Screens) {
		return nil
	}
	g, s := w.Gardens[si], w.Env.Screens[si]
	inset := 60 * w.U
	roll := w.rng.Float64()
	var growing []int
	for i, f := range g.Flowers {
		if f.Growth < 1 && math.Abs(s.Work.MinX+f.X-c.Pos.X) < 450*w.U {
			growing = append(growing, i)
		}
	}
	switch {
	case len(growing) > 0 && roll < 0.55:
		i := growing[w.rng.Intn(len(growing))]
		return &tendTask{mode: tendWater, x: s.Work.MinX + g.Flowers[i].X - c.Facing*18*w.U, screen: si, flower: i}
	case len(g.Flowers) < MaxFlowers && roll < 0.8:
		x := clamp(c.Pos.X+(w.rng.Float64()-0.5)*400*w.U, s.Work.MinX+inset, s.Work.MaxX-inset)
		return &tendTask{mode: tendPlant, x: x, screen: si, flower: -1}
	default:
		x := clamp(c.Pos.X+(w.rng.Float64()-0.5)*500*w.U, s.Work.MinX+inset, s.Work.MaxX-inset)
		return &tendTask{mode: tendMow, x: x, screen: si, flower: -1}
	}
}

func (w *World) startTend(c *Creature) bool {
	t := w.pickTend(c)
	if t == nil {
		return false
	}
	c.tend = t
	c.Facing = sign(t.x - c.Pos.X)
	c.set(ActTend, 25) // time limit for the whole errand
	return true
}

func (w *World) updateTend(c *Creature, dt float64, s Surface) {
	t := c.tend
	if (c.Timer <= 0 && !t.arrived) || t.screen >= len(w.Gardens) {
		c.tend = nil
		c.set(ActIdle, 1)
		return
	}
	if !t.arrived {
		if math.Abs(t.x-c.Pos.X) < 6*w.U {
			t.arrived = true
			c.AnimTime = 0
			switch t.mode {
			case tendWater:
				c.Timer = 2.6
				if t.flower >= 0 && t.flower < len(w.Gardens[t.screen].Flowers) {
					c.Facing = sign(w.Env.Screens[t.screen].Work.MinX + w.Gardens[t.screen].Flowers[t.flower].X - c.Pos.X)
				}
			case tendPlant:
				c.Timer = 1.6
			case tendMow:
				c.Timer = 2.4 + w.rng.Float64()*2
			}
			return
		}
		c.Facing = sign(t.x - c.Pos.X)
		if !w.move(c, dt, c.Species.WalkSpeed*w.U, s, 1) {
			c.tend = nil
			c.set(ActIdle, 0.5)
		}
		return
	}
	if t.mode == tendMow {
		if !w.move(c, dt, c.Species.WalkSpeed*w.U*0.45, s, 1) {
			c.Facing = -c.Facing
		}
	}
	if c.Timer > 0 {
		return
	}
	g := w.Gardens[t.screen]
	switch t.mode {
	case tendWater:
		if t.flower >= 0 && t.flower < len(g.Flowers) {
			f := &g.Flowers[t.flower]
			before := f.Stage()
			f.Growth = math.Min(1, f.Growth+0.35)
			if f.Stage() != before {
				g.Version++
			}
		}
	case tendPlant:
		if len(g.Flowers) < MaxFlowers {
			x := c.Pos.X + c.Facing*16*w.U - w.Env.Screens[t.screen].Work.MinX
			g.Flowers = append(g.Flowers, Flower{X: x, Kind: w.rng.Intn(5), Growth: 0.1})
			g.Version++
		}
	}
	c.tend = nil
	c.Energy = math.Max(0, c.Energy-0.03)
	// A little pleased bounce now and then.
	if w.rng.Float64() < 0.3 {
		w.emit("heart", c.Pos.Add(Vec2{0, -c.Size(w.U).Y * 0.8}), Vec2{0, -40 * w.U}, 1.1)
	}
	c.set(ActIdle, 0.8+w.rng.Float64())
}
