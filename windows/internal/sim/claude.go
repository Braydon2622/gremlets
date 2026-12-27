package sim

import "math"

// Claude Code awareness: while Claude works, one Gremlet sits and works on a tiny laptop near the cursor's screen.
// When Claude stops, it throws a short dance party with whoever is nearby.

// Worker returns the Gremlet working for Claude, if any.
func (w *World) Worker() *Creature {
	for _, c := range w.Creatures {
		if c.job != jobNone {
			return c
		}
	}
	return nil
}

func (w *World) updateClaude(dt float64) {
	worker := w.Worker()
	if w.claudeWorking {
		if worker == nil && len(w.Creatures) > 0 && len(w.Env.Screens) > 0 {
			best, bd := (*Creature)(nil), math.Inf(1)
			for _, c := range w.Creatures {
				if c.Act == ActDragged {
					continue
				}
				d := 0.0
				if w.ScreenOf(c.Pos) != w.claudeScreen {
					d = 1e6
				}
				if w.Cursor != nil {
					d += math.Abs(c.Pos.X - w.Cursor.X)
				}
				if d < bd {
					best, bd = c, d
				}
			}
			if best != nil {
				best.job = jobTravel
				best.jobScreen = w.claudeScreen
				best.tend = nil
				best.hasTarget = false
				if best.IsGrounded() && best.Act != ActWalk {
					best.set(ActIdle, 0)
				}
			}
		}
		return
	}
	if worker != nil {
		wasWorking := worker.job == jobWorking
		worker.job = jobNone
		worker.hasTarget = false
		if wasWorking && worker.IsGrounded() {
			w.celebrate(worker)
		} else if worker.IsGrounded() {
			worker.set(ActIdle, 0.5)
		}
	}
}

func (w *World) celebrate(c *Creature) {
	c.set(ActDance, 4.5)
	top := c.Pos.Add(Vec2{0, -c.Size(w.U).Y})
	for i := 0; i < 6; i++ {
		a := float64(i) / 6 * 2 * math.Pi
		w.emit("spark", top, Vec2{math.Cos(a) * 90 * w.U, math.Sin(a)*60*w.U - 60*w.U}, 1.0)
	}
	for _, o := range w.Creatures {
		if o == c || !o.IsGrounded() || o.IsAsleep() || o.Act == ActDragged || o.job != jobNone {
			continue
		}
		if math.Abs(o.Pos.Y-c.Pos.Y) < 300*w.U && math.Abs(o.Pos.X-c.Pos.X) < 700*w.U {
			o.tend = nil
			o.hasTarget = false
			o.Facing = sign(c.Pos.X - o.Pos.X)
			o.set(ActDance, 3+w.rng.Float64()*1.5)
		}
	}
}

// updateJob runs the worker; true when it handled this step.
func (w *World) updateJob(c *Creature, dt float64, s Surface) bool {
	if c.jobScreen >= len(w.Env.Screens) {
		c.jobScreen = 0
	}
	scr := w.Env.Screens[c.jobScreen]
	switch c.job {
	case jobTravel:
		if c.Act == ActCrouch {
			return false // mid-hop
		}
		if w.ScreenOf(c.Pos) != c.jobScreen {
			// Pop over to the right screen: drop in from the top, near the cursor.
			x := (scr.Work.MinX + scr.Work.MaxX) / 2
			if w.Cursor != nil {
				x = clamp(w.Cursor.X, scr.Work.MinX+80*w.U, scr.Work.MaxX-80*w.U)
			}
			c.Pos = Vec2{x, scr.Work.MinY + c.Size(w.U).Y + 4}
			c.Ground = 0
			c.Vel = Vec2{}
			c.set(ActAirborne, 0)
			return true
		}
		if !IsFloor(c.Ground) {
			// Hop down off the window onto the floor.
			c.ignoreOwner, c.ignoreUntil = c.Ground, w.Clock+1.5
			c.Ground = 0
			c.Vel = Vec2{c.Facing * 60 * w.U, -260 * w.U}
			c.set(ActAirborne, 0)
			return true
		}
		if !c.hasTarget {
			cx := (scr.Work.MinX + scr.Work.MaxX) / 2
			if w.Cursor != nil {
				cx = w.Cursor.X
			}
			side := 1.0
			if cx > (scr.Work.MinX+scr.Work.MaxX)/2 {
				side = -1
			}
			c.targetX = clamp(cx+side*150*w.U, scr.Work.MinX+70*w.U, scr.Work.MaxX-70*w.U)
			c.hasTarget = true
		}
		if math.Abs(c.targetX-c.Pos.X) < 6*w.U {
			c.hasTarget = false
			c.job = jobWorking
			if w.Cursor != nil {
				c.Facing = sign(w.Cursor.X - c.Pos.X)
			}
			c.set(ActWork, 1)
			return true
		}
		if c.Act != ActWalk {
			c.set(ActWalk, 1)
		}
		c.Facing = sign(c.targetX - c.Pos.X)
		if !w.move(c, dt, c.Species.WalkSpeed*w.U*1.2, s, 0) {
			c.targetX = c.Pos.X
		}
		return true
	case jobWorking:
		if c.Act != ActWork {
			c.set(ActWork, 1)
		}
		c.Energy = math.Max(c.Energy, 0.5)
		return true
	}
	return false
}
