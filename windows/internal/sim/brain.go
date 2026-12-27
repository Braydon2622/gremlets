package sim

import "math"

// Utility AI: when a Gremlet finishes what it's doing, every candidate gets a weight from its energy, its species,
// what's around it and your pace, and one is picked by weighted chance. Adding a behaviour is one more add() call.

type choice struct {
	name   string
	weight float64
	start  func()
}

// paceBias scales a choice's weight by what you're up to.
var paceBias = map[Pace]map[string]float64{
	PaceBusy:     {"idle": 1.4, "tend": 2.2, "walk": 0.8, "hop": 0.4, "jumpUp": 0.6, "fly": 0.6, "dance": 0.3, "chase": 0.3, "special": 0.6},
	PaceMusic:    {"dance": 9, "joinDance": 2, "hop": 1.5, "wave": 1.3},
	PaceWatching: {"idle": 2.2, "walk": 0.5, "hop": 0.4, "jumpUp": 0.7, "chase": 0.3, "dance": 0.4, "tend": 0.6, "napTogether": 1.5},
	PacePlay:     {"hop": 2.5, "jumpUp": 1.6, "chase": 2, "fly": 1.5, "special": 1.8, "walk": 1.2, "idle": 0.7},
	PaceAway:     {"sleep": 6, "napTogether": 3, "walk": 0.3, "hop": 0.2, "dance": 0.1},
}

func decide(c *Creature, w *World) {
	var cs []choice
	e := c.Energy
	U := w.U
	add := func(name string, wt float64, f func()) {
		if wt > 0 {
			if b, ok := paceBias[w.Pace][name]; ok {
				wt *= b
			}
			cs = append(cs, choice{name, wt, f})
		}
	}

	add("idle", 1.0, func() {
		c.Variant = "idle"
		if w.rng.Float64() < 0.35 {
			c.Variant = "look"
		}
		c.set(ActIdle, 1.2+w.rng.Float64()*2.3)
	})
	add("walk", 1.3*(0.4+e), func() {
		if w.rng.Intn(2) == 0 {
			c.Facing = -c.Facing
		}
		c.edgeDecided = false
		c.set(ActWalk, 1.5+w.rng.Float64()*3)
	})
	add("hop", 0.3*e, func() {
		h := (30 + w.rng.Float64()*30) * U * c.Species.JumpPower
		w.launch(c, Vec2{c.Facing * (40 + w.rng.Float64()*70) * U, -math.Sqrt(2 * w.Gravity * h)})
	})
	if v, ok := w.jumpTarget(c, true); ok {
		add("jumpUp", 1.1*(0.3+e), func() { w.launch(c, v) })
	}
	if !IsFloor(c.Ground) {
		if v, ok := w.jumpTarget(c, false); ok {
			add("jumpDown", 0.5, func() { w.launch(c, v) })
		}
	}
	if c.Species.Flies {
		add("fly", 0.8*(0.3+e), func() { w.startFlight(c, nil) })
	}
	add("special", 0.3*(0.3+e), func() { c.set(ActSpecial, math.Max(0.6, c.animLength("special"))) })
	if IsFloor(c.Ground) {
		add("tend", 0.9, func() {
			if !w.startTend(c) {
				c.set(ActIdle, 1)
			}
		})
	}
	add("dance", 0.1*e, func() { c.set(ActDance, 2.5+w.rng.Float64()*3) })
	if e < 0.55 {
		add("sleep", (0.55-e)*6*c.Species.Sleepiness, func() { c.set(ActYawn, c.animLength("yawn")) })
	} else if w.Pace == PaceAway {
		add("sleep", 0.5, func() { c.set(ActYawn, c.animLength("yawn")) })
	}

	// The pointer.
	if cur := w.Cursor; cur != nil && math.Abs(cur.Y-c.Pos.Y) < 220*U {
		dx := math.Abs(cur.X - c.Pos.X)
		if dx > 40*U && dx < 700*U {
			add("chase", 0.4*e, func() {
				c.targetX, c.hasTarget = cur.X, true
				c.Facing = sign(cur.X - c.Pos.X)
				c.set(ActAlert, math.Max(0.3, c.animLength("alert")))
				w.emit("bang", c.Pos.Add(Vec2{0, -c.Size(U).Y * 0.95}), Vec2{0, -20 * U}, 0.6)
			})
		}
		if dx < 240*U {
			add("wave", 0.5, func() {
				c.Facing = sign(cur.X - c.Pos.X)
				c.set(ActWave, 1.3)
			})
		}
	}

	// Friends close by, on the same level.
	var friends []*Creature
	for _, o := range w.Creatures {
		if o != c && o.IsGrounded() && math.Abs(o.Pos.Y-c.Pos.Y) < 3 && math.Abs(o.Pos.X-c.Pos.X) < 360*U {
			friends = append(friends, o)
		}
	}
	for _, f := range friends {
		if f.Act == ActDance {
			f := f
			add("joinDance", 1.4, func() {
				c.Facing = sign(f.Pos.X - c.Pos.X)
				c.set(ActDance, math.Max(1.5, f.Timer))
			})
			break
		}
	}
	for _, f := range friends {
		if f.IsAsleep() || f.Act == ActDragged || w.Clock-c.lastGreet[f.ID] < 90 {
			continue
		}
		f := f
		add("greet", 0.8, func() {
			c.lastGreet[f.ID], f.lastGreet[c.ID] = w.Clock, w.Clock
			c.Facing = sign(f.Pos.X - c.Pos.X)
			c.set(ActWave, 1.4)
			if f.Act == ActIdle || f.Act == ActWalk {
				f.Facing = -c.Facing
				f.hasTarget = false
				f.set(ActWave, 1.4)
			}
			mid := c.Pos.Add(f.Pos).Mul(0.5).Add(Vec2{0, -c.Size(U).Y * 0.9})
			w.emit("heart", mid, Vec2{0, -40 * U}, 1.2)
		})
		break
	}
	if e < 0.75 {
		for _, f := range friends {
			if f.IsAsleep() {
				f := f
				add("napTogether", 1.6, func() {
					side := sign(c.Pos.X - f.Pos.X)
					c.targetX = f.Pos.X + side*f.Size(U).X*0.45
					c.hasTarget = true
					c.Facing = sign(c.targetX - c.Pos.X)
					c.set(ActWalk, 8) // walks over; nap starts on arrival
					c.napAfter = true
				})
				break
			}
		}
	}
	pick(cs, w)
}

func pick(cs []choice, w *World) {
	total := 0.0
	for _, c := range cs {
		total += c.weight
	}
	r := w.rng.Float64() * total
	for _, c := range cs {
		if r < c.weight {
			c.start()
			return
		}
		r -= c.weight
	}
	if len(cs) > 0 {
		cs[len(cs)-1].start()
	}
}
