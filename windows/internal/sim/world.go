package sim

import (
	"math"
	"math/rand"
	"sort"

	"gremlets/internal/sprite"
)

// Particle is a little fire-and-forget effect: a heart, a Z, a note, a water drop, a sparkle, a grass clipping.
type Particle struct {
	Kind     string
	Pos, Vel Vec2
	Age      float64
	Life     float64
	Gravity  float64
}

// World is the whole simulation.
type World struct {
	U       float64 // DPI scale
	Gravity float64
	MaxFall float64
	Clock   float64

	Env       Env
	surfaces  []Surface
	prevRects map[int64]Rect
	// RiddenMovedAt is the clock time a window someone stands on last moved (the app polls windows faster then).
	RiddenMovedAt float64

	Creatures []*Creature
	nextID    int
	rng       *rand.Rand

	Cursor      *Vec2
	lastCursor  *Vec2
	cursorSpeed float64

	Pace Pace
	Away bool

	claudeWorking bool
	claudeScreen  int
	celebrateLeft float64

	Gardens   []*Garden
	Particles []Particle

	dragging    *Creature
	dragSamples []dragSample
}

type dragSample struct {
	t float64
	p Vec2
}

// New makes an empty world for DPI scale u.
func New(u float64, seed int64) *World {
	if u <= 0 {
		u = 1
	}
	return &World{U: u, Gravity: 2200 * u, MaxFall: 2600 * u, rng: rand.New(rand.NewSource(seed)), prevRects: map[int64]Rect{}}
}

// Surfaces is the current set of platforms.
func (w *World) Surfaces() []Surface { return w.surfaces }

// SetEnv gives the world a new snapshot of screens and windows. Creatures standing on a window that moved move
// with it; if their window went away they fall on the next step.
func (w *World) SetEnv(env Env) {
	rects := make(map[int64]Rect, len(env.Windows))
	for _, win := range env.Windows {
		rects[win.ID] = win.Rect
	}
	for _, c := range w.Creatures {
		if c.Ground <= 0 || c.Act == ActDragged {
			continue
		}
		old, ok1 := w.prevRects[c.Ground]
		nr, ok2 := rects[c.Ground]
		if !ok1 || !ok2 {
			continue
		}
		d := Vec2{nr.MinX - old.MinX, nr.MinY - old.MinY}
		if d.X != 0 || d.Y != 0 {
			c.Pos = c.Pos.Add(d)
			c.prevPos = c.prevPos.Add(d)
			w.RiddenMovedAt = w.Clock
		}
	}
	w.prevRects = rects
	w.Env = env
	w.surfaces = BuildSurfaces(env, w.U)
	w.syncGardens()
}

// Add puts a new Gremlet in the world, dropping in from above `at` (or a random spot when at is nil).
func (w *World) Add(sp *sprite.Species, at *Vec2) *Creature {
	w.nextID++
	c := &Creature{ID: w.nextID, Species: sp, Facing: 1, Energy: 0.6 + w.rng.Float64()*0.4, lastGreet: map[int]float64{}}
	if w.rng.Intn(2) == 0 {
		c.Facing = -1
	}
	var p Vec2
	if at != nil {
		p = *at
	} else if len(w.Env.Screens) > 0 {
		s := w.Env.Screens[w.rng.Intn(len(w.Env.Screens))]
		p = Vec2{s.Work.MinX + 80*w.U + w.rng.Float64()*math.Max(1, s.Work.W()-160*w.U), s.Work.MinY + 40*w.U}
	}
	c.Pos, c.prevPos = p, p
	c.soft = true // a gentle first landing, not a dizzy one
	c.set(ActAirborne, 0)
	w.Creatures = append(w.Creatures, c)
	return c
}

// Remove takes a Gremlet out of the world.
func (w *World) Remove(id int) {
	for i, c := range w.Creatures {
		if c.ID == id {
			if w.dragging == c {
				w.dragging = nil
			}
			w.Creatures = append(w.Creatures[:i], w.Creatures[i+1:]...)
			return
		}
	}
}

// Creature finds a creature by ID.
func (w *World) Creature(id int) *Creature {
	for _, c := range w.Creatures {
		if c.ID == id {
			return c
		}
	}
	return nil
}

// SetCursor updates where the pointer is (nil when unknown).
func (w *World) SetCursor(p *Vec2) {
	if p == nil {
		w.Cursor = nil
		return
	}
	cp := *p
	w.Cursor = &cp
}

// SetClaude says whether Claude Code is working right now, and which screen the cursor is on.
func (w *World) SetClaude(working bool, screen int) {
	if screen >= 0 {
		w.claudeScreen = screen
	}
	w.claudeWorking = working
}

// ClaudeWorking reports the last value given to SetClaude.
func (w *World) ClaudeWorking() bool { return w.claudeWorking }

// SetAway: no keyboard or mouse for a while. Everyone settles down for a nap; coming back wakes them.
func (w *World) SetAway(away bool) {
	if away == w.Away {
		return
	}
	w.Away = away
	for _, c := range w.Creatures {
		if !c.IsGrounded() || c.job != jobNone {
			continue
		}
		if away && (c.Act == ActIdle || c.Act == ActWalk) {
			c.set(ActYawn, c.animLength("yawn")+w.rng.Float64()*2)
		}
		if !away && c.Act == ActSleep {
			c.Timer = 0.2 + w.rng.Float64()*1.5 // staggered wake-up
			c.Energy = 1
		}
	}
}

// ScreenOf returns the index of the screen containing p, or the nearest one.
func (w *World) ScreenOf(p Vec2) int {
	if i := screenAt(w.Env.Screens, p); i >= 0 {
		return i
	}
	best, bd := -1, math.Inf(1)
	for i, s := range w.Env.Screens {
		cx := clamp(p.X, s.Bounds.MinX, s.Bounds.MaxX)
		cy := clamp(p.Y, s.Bounds.MinY, s.Bounds.MaxY)
		if d := math.Hypot(p.X-cx, p.Y-cy); d < bd {
			best, bd = i, d
		}
	}
	return best
}

// MovingFast reports whether anything needs a high frame rate (dragged, flying, falling).
func (w *World) MovingFast() bool {
	for _, c := range w.Creatures {
		if c.Act == ActDragged || c.Act == ActAirborne || c.Act == ActFly {
			return true
		}
	}
	return false
}

// DesiredHz is the loop rate the world wants right now.
func (w *World) DesiredHz() float64 {
	if w.MovingFast() {
		return 60
	}
	moving := len(w.Particles) > 0
	allAsleep := len(w.Creatures) > 0
	for _, c := range w.Creatures {
		switch c.Act {
		case ActWalk, ActChase, ActDance, ActTend, ActPet:
			moving = true
		}
		if c.Act != ActSleep {
			allAsleep = false
		}
	}
	switch {
	case moving:
		return 30
	case allAsleep:
		return 8
	default:
		return 15
	}
}

// --- Input ---

// HitTest returns the creature whose opaque pixels are under p (front-most first), or nil.
func (w *World) HitTest(p Vec2) *Creature {
	for i := len(w.Creatures) - 1; i >= 0; i-- {
		c := w.Creatures[i]
		r := c.Rect(w.U)
		if !r.Contains(p) {
			continue
		}
		px := float64(c.PixelSize(w.U))
		sx := int((p.X - r.MinX) / px)
		sy := int((p.Y - r.MinY) / px)
		if c.Facing < 0 {
			sx = c.Species.Sheet.W - 1 - sx
		}
		if c.Species.Sheet.Opaque(c.Frame(), sx, sy, 1) {
			return c
		}
	}
	return nil
}

// Grab starts dragging the creature under p. Returns false if there is none.
func (w *World) Grab(p Vec2) bool {
	c := w.HitTest(p)
	if c == nil {
		return false
	}
	w.dragging = c
	c.dragOffset = c.Pos.Sub(p)
	c.Ground = 0
	c.tend = nil
	c.hasTarget = false
	if c.job == jobWorking {
		c.job = jobTravel // it walks back to its laptop after
	}
	c.Vel = Vec2{}
	c.set(ActDragged, 0)
	w.dragSamples = []dragSample{{w.Clock, p}}
	return true
}

// Dragging reports whether something is held.
func (w *World) Dragging() bool { return w.dragging != nil }

// DragTo moves the held creature with the pointer.
func (w *World) DragTo(p Vec2) {
	c := w.dragging
	if c == nil {
		return
	}
	c.Pos = p.Add(c.dragOffset)
	// Face the way it's being pulled.
	if len(w.dragSamples) > 0 {
		if dx := p.X - w.dragSamples[len(w.dragSamples)-1].p.X; math.Abs(dx) > 2 {
			c.Facing = sign(dx)
		}
	}
	w.dragSamples = append(w.dragSamples, dragSample{w.Clock, p})
	if len(w.dragSamples) > 30 {
		w.dragSamples = w.dragSamples[len(w.dragSamples)-30:]
	}
}

// Release drops (or throws) the held creature.
func (w *World) Release(p Vec2) {
	c := w.dragging
	if c == nil {
		return
	}
	w.DragTo(p)
	w.dragging = nil
	var first *dragSample
	for i := range w.dragSamples {
		if w.Clock-w.dragSamples[i].t <= 0.1 {
			first = &w.dragSamples[i]
			break
		}
	}
	v := Vec2{}
	if first != nil && w.Clock-first.t > 0.01 {
		v = p.Sub(first.p).Mul(1 / (w.Clock - first.t))
	}
	if l := v.Len(); l > 2400*w.U {
		v = v.Mul(2400 * w.U / l)
	}
	c.Vel = v
	c.set(ActAirborne, 0)
	w.dragSamples = nil
}

// --- Step ---

// Step advances the simulation by dt seconds.
func (w *World) Step(rawDt float64) {
	dt := clamp(rawDt, 0, 1.0/20)
	w.Clock += dt
	if w.Cursor != nil {
		if w.lastCursor != nil && dt > 0 {
			w.cursorSpeed = w.cursorSpeed*0.5 + w.Cursor.Sub(*w.lastCursor).Len()/dt*0.5
		}
		lc := *w.Cursor
		w.lastCursor = &lc
	} else {
		w.lastCursor = nil
		w.cursorSpeed = 0
	}
	for _, c := range w.Creatures {
		c.prevPos = c.Pos
	}
	w.updateClaude(dt)
	order := append([]*Creature(nil), w.Creatures...)
	sort.SliceStable(order, func(i, j int) bool { return order[i].Pos.Y > order[j].Pos.Y })
	for _, c := range order {
		w.update(c, dt)
	}
	w.checkPetting(dt)
	w.checkStartle()
	w.updateParticles(dt)
}

func (w *World) update(c *Creature, dt float64) {
	c.AnimTime += dt
	c.startleCool = math.Max(0, c.startleCool-dt)
	switch {
	case c.Act == ActSleep:
		c.Energy = math.Min(1, c.Energy+dt*0.05)
	case c.Act != ActDragged:
		drain := 1.0 / 700
		if c.Act == ActWalk || c.Act == ActChase || c.Act == ActDance || c.Act == ActFly {
			drain *= 1.6
		}
		if w.Pace == PaceBusy {
			drain *= 0.7
		}
		c.Energy = math.Max(0, c.Energy-dt*drain)
	}
	w.ambientFX(c, dt)

	switch c.Act {
	case ActDragged:
		return
	case ActAirborne:
		w.integrateAirborne(c, dt)
		return
	case ActFly:
		c.Timer -= dt
		w.updateFlight(c, dt)
		return
	}

	support, ok := w.supportFor(c)
	if !ok {
		walking := c.Act == ActWalk || c.Act == ActChase || (c.Act == ActTend && c.tend != nil && !c.tend.arrived)
		c.Ground = 0
		c.Vel = Vec2{}
		if walking {
			c.Vel.X = c.Facing * c.Species.WalkSpeed * w.U * 0.6
		}
		c.tend = nil
		c.set(ActAirborne, 0)
		return
	}
	c.Pos.Y = support.Y
	c.Ground = support.Owner
	c.Timer -= dt

	if c.job != jobNone && w.updateJob(c, dt, support) {
		return
	}
	if c.Act == ActTend && c.tend != nil {
		w.updateTend(c, dt, support)
		return
	}
	switch c.Act {
	case ActIdle:
		w.faceCursor(c)
	case ActWalk, ActChase:
		w.walk(c, dt, support)
	case ActCrouch:
		if c.Timer <= 0 {
			c.Vel = c.pending
			if math.Abs(c.Vel.X) > 1 {
				c.Facing = sign(c.Vel.X)
			}
			c.Ground = 0
			c.Pos.Y -= 1
			c.set(ActAirborne, 0)
			return
		}
	case ActYawn:
		if c.Timer <= 0 {
			d := (12 + w.rng.Float64()*16) * clamp(c.Species.Sleepiness, 0.6, 1.6)
			if w.Away {
				d = 600
			}
			c.set(ActSleep, d)
		}
		return
	case ActSleep:
		if w.Away {
			return
		}
		if c.Timer <= 0 || c.Energy >= 1 {
			c.set(ActWake, c.animLength("wake"))
			if w.Cursor != nil && math.Abs(w.Cursor.X-c.Pos.X) < 600*w.U {
				c.Facing = sign(w.Cursor.X - c.Pos.X)
			}
		}
		return
	case ActAlert:
		if c.Timer <= 0 {
			c.set(ActChase, 6)
		}
		return
	}
	if c.Timer <= 0 && c.Act != ActCrouch {
		c.napAfter = false
		c.hasTarget = false
		decide(c, w)
	}
}

func (w *World) supportFor(c *Creature) (Surface, bool) {
	var best Surface
	found := false
	for _, s := range w.surfaces {
		if math.Abs(s.Y-c.Pos.Y) <= 2 && s.Supports(c.Pos.X) {
			if s.Owner == c.Ground {
				return s, true
			}
			if !found || s.Y < best.Y {
				best, found = s, true
			}
		}
	}
	return best, found
}

func (w *World) limits(c *Creature, y float64) (float64, float64) {
	i := w.ScreenOf(Vec2{c.Pos.X, y})
	if i < 0 {
		return -1e9, 1e9
	}
	s := w.Env.Screens[i]
	lo, hi := s.Bounds.MinX, s.Bounds.MaxX
	// Extend across monitors that touch at this height.
	for changed := true; changed; {
		changed = false
		for _, o := range w.Env.Screens {
			if y < o.Bounds.MinY || y >= o.Bounds.MaxY {
				continue
			}
			if math.Abs(o.Bounds.MinX-hi) < 2 {
				hi, changed = o.Bounds.MaxX, true
			}
			if math.Abs(o.Bounds.MaxX-lo) < 2 {
				lo, changed = o.Bounds.MinX, true
			}
		}
	}
	inset := c.Size(w.U).X * 0.3
	return lo + inset, hi - inset
}

// move walks a grounded creature; false if it turned around.
func (w *World) move(c *Creature, dt, speed float64, s Surface, ledgeTurn float64) bool {
	nx := c.Pos.X + c.Facing*speed*dt
	lo, hi := w.limits(c, c.Pos.Y-1)
	if (nx < lo && nx < c.Pos.X) || (nx > hi && nx > c.Pos.X) {
		c.Facing = -c.Facing
		return false
	}
	if !s.Supports(nx) {
		// A neighbouring platform at about the same height: step across.
		for _, o := range w.surfaces {
			if o.Owner != s.Owner && math.Abs(o.Y-s.Y) <= 8*w.U && o.Supports(nx) {
				c.Pos.X, c.Pos.Y, c.Ground = nx, o.Y, o.Owner
				return true
			}
		}
		if !c.edgeDecided {
			c.edgeDecided = true
			if w.rng.Float64() < ledgeTurn {
				c.Facing = -c.Facing
				return false
			}
		}
	} else {
		c.edgeDecided = false
	}
	c.Pos.X = nx
	return true
}

func (w *World) walk(c *Creature, dt float64, s Surface) {
	if c.Act == ActChase {
		if w.Cursor != nil && math.Abs(w.Cursor.Y-c.Pos.Y) < 260*w.U {
			c.targetX, c.hasTarget = w.Cursor.X, true
		}
		if c.hasTarget {
			if math.Abs(c.targetX-c.Pos.X) < 14*w.U {
				c.hasTarget = false
				c.set(ActReact, c.animLength("react")+0.15)
				return
			}
			c.Facing = sign(c.targetX - c.Pos.X)
		}
		if !w.move(c, dt, c.Species.WalkSpeed*w.U*1.6, s, 1) {
			c.set(ActIdle, 1)
		}
		return
	}
	if c.hasTarget {
		if math.Abs(c.targetX-c.Pos.X) < 5*w.U {
			c.hasTarget = false
			c.Timer = 0
			if c.napAfter {
				c.napAfter = false
				c.set(ActYawn, c.animLength("yawn"))
			}
			return
		}
		c.Facing = sign(c.targetX - c.Pos.X)
		if !w.move(c, dt, c.Species.WalkSpeed*w.U*1.15, s, 0) {
			c.hasTarget = false
			c.set(ActIdle, 0.5)
		}
		return
	}
	w.move(c, dt, c.Species.WalkSpeed*w.U, s, 0.65)
}

func (w *World) faceCursor(c *Creature) {
	if w.Cursor == nil {
		return
	}
	dx := w.Cursor.X - c.Pos.X
	sz := c.Size(w.U)
	if math.Abs(dx) > 14*w.U && math.Abs(dx) < 260*w.U && math.Abs(w.Cursor.Y-(c.Pos.Y-sz.Y/2)) < 180*w.U {
		c.Facing = sign(dx)
	}
}

func (w *World) integrateAirborne(c *Creature, dt float64) {
	prev := c.Pos
	c.Vel.Y = math.Min(c.Vel.Y+w.Gravity*dt, w.MaxFall)
	if c.Species.Floats && c.Vel.Y > 0 {
		c.Vel.Y = math.Min(c.Vel.Y, 520*w.U) // floaty ones drift down gently
	}
	next := prev.Add(c.Vel.Mul(dt))
	lo, hi := w.limits(c, next.Y)
	if next.X < lo || next.X > hi {
		next.X = clamp(next.X, lo, hi)
		c.Vel.X = -c.Vel.X * 0.45
		if c.Vel.X != 0 {
			c.Facing = sign(c.Vel.X)
		}
	}
	if i := w.ScreenOf(Vec2{next.X, prev.Y}); i >= 0 {
		top := w.Env.Screens[i].Bounds.MinY + c.Size(w.U).Y
		if next.Y < top {
			next.Y = top
			c.Vel.Y = math.Max(c.Vel.Y, 0) * 0.3
		}
	}
	if c.Vel.Y >= 0 {
		var land *Surface
		for i := range w.surfaces {
			s := &w.surfaces[i]
			if c.ignoreOwner != 0 && s.Owner == c.ignoreOwner && w.Clock < c.ignoreUntil {
				continue
			}
			if prev.Y <= s.Y+0.5 && next.Y >= s.Y && s.Supports(next.X) {
				if land == nil || s.Y < land.Y {
					land = s
				}
			}
		}
		if land != nil {
			impact := c.Vel.Y
			if c.soft {
				impact, c.soft = math.Min(impact, 1000*w.U), false
			}
			next.Y = land.Y
			c.Pos = next
			c.Vel = Vec2{}
			c.Ground = land.Owner
			c.edgeDecided = false
			c.ignoreOwner = 0
			switch {
			case impact > 1700*w.U:
				c.set(ActDizzy, 1.9)
			case impact > 900*w.U:
				c.set(ActLand, math.Max(0.3, c.animLength("land")))
			default:
				c.set(ActLand, 0.14)
			}
			return
		}
	}
	c.Pos = next
	// Safety net: fell out of every screen (a monitor unplugged): back to the top of the first screen.
	lowest := -math.MaxFloat64
	for _, s := range w.Env.Screens {
		lowest = math.Max(lowest, s.Bounds.MaxY)
	}
	if len(w.Env.Screens) > 0 && (c.Pos.Y > lowest+200*w.U || !c.Pos.Finite() || w.ScreenOf(c.Pos) < 0) {
		s := w.Env.Screens[0]
		c.Pos = Vec2{(s.Work.MinX + s.Work.MaxX) / 2, s.Work.MinY + c.Size(w.U).Y + 10}
		c.Vel = Vec2{}
	}
}

// launch crouches for a moment, then jumps with velocity v.
func (w *World) launch(c *Creature, v Vec2) {
	c.pending = v
	if math.Abs(v.X) > 1 {
		c.Facing = sign(v.X)
	}
	c.set(ActCrouch, 0.12)
}

// jumpVelocity solves the ballistic jump from c's feet to (x, y), arriving from an apex a little above.
func (w *World) jumpVelocity(c *Creature, x, y float64) Vec2 {
	h := c.Pos.Y - y // > 0: target is higher
	apex := math.Max(h, 0) + 40*w.U
	vy := math.Sqrt(2 * w.Gravity * apex)
	t := (vy + math.Sqrt(math.Max(0, vy*vy-2*w.Gravity*h))) / w.Gravity
	return Vec2{(x - c.Pos.X) / t, -vy}
}

func (w *World) maxJump(c *Creature) float64 { return 330 * w.U * c.Species.JumpPower }

// jumpTarget picks a window top within reach and returns the velocity to get there.
func (w *World) jumpTarget(c *Creature, up bool) (Vec2, bool) {
	var opts []Surface
	for _, s := range w.surfaces {
		if s.Owner == c.Ground || s.Width() < 50*w.U {
			continue
		}
		dh := c.Pos.Y - s.Y
		if up && (dh < 30*w.U || dh > w.maxJump(c)) {
			continue
		}
		if !up && (dh > -30*w.U || dh < -500*w.U) {
			continue
		}
		x := clamp(c.Pos.X, s.MinX+24*w.U, s.MaxX-24*w.U)
		if math.Abs(x-c.Pos.X) > 520*w.U {
			continue
		}
		opts = append(opts, s)
	}
	if len(opts) == 0 {
		return Vec2{}, false
	}
	s := opts[w.rng.Intn(len(opts))]
	inset := math.Min(30*w.U, s.Width()/2-1)
	x := s.MinX + inset + w.rng.Float64()*math.Max(0, s.Width()-2*inset)
	if math.Abs(x-c.Pos.X) > 520*w.U {
		x = clamp(c.Pos.X, s.MinX+inset, s.MaxX-inset)
	}
	if !up {
		c.ignoreOwner, c.ignoreUntil = 0, 0
	}
	return w.jumpVelocity(c, x, s.Y), true
}

func (w *World) startFlight(c *Creature, away *Vec2) {
	var opts []Surface
	for _, s := range w.surfaces {
		if s.Width() < 40*w.U {
			continue
		}
		x := clamp(c.Pos.X, s.MinX+20*w.U, s.MaxX-20*w.U)
		if away != nil && (x-away.X)*(c.Pos.X-away.X) < 0 {
			continue
		}
		if math.Abs(x-c.Pos.X) < 800*w.U && math.Abs(s.Y-c.Pos.Y) > 20*w.U {
			opts = append(opts, s)
		}
	}
	if len(opts) == 0 {
		w.launch(c, Vec2{c.Facing * 80 * w.U, -500 * w.U})
		return
	}
	s := opts[w.rng.Intn(len(opts))]
	inset := math.Min(40*w.U, s.Width()/2-1)
	tx := s.MinX + inset + w.rng.Float64()*math.Max(0, s.Width()-2*inset)
	if math.Abs(tx-c.Pos.X) > 800*w.U {
		tx = clamp(c.Pos.X, s.MinX+inset, s.MaxX-inset)
	}
	c.flyTarget = Vec2{tx, s.Y}
	c.Ground = 0
	c.Vel = Vec2{c.Facing * 40 * w.U, -220 * w.U}
	c.Facing = sign(tx - c.Pos.X)
	c.set(ActFly, 7)
}

func (w *World) updateFlight(c *Creature, dt float64) {
	aim := c.flyTarget.Add(Vec2{0, -34 * w.U})
	to := aim.Sub(c.Pos)
	dist := to.Len()
	speed := math.Min(260*w.U, dist*2.5+30*w.U)
	desired := Vec2{}
	if dist > 0.1 {
		desired = to.Mul(speed / dist)
	}
	desired.Y += math.Sin(w.Clock*7+float64(c.ID)) * 45 * w.U
	k := math.Min(1, 3.2*dt)
	c.Vel = c.Vel.Add(desired.Sub(c.Vel).Mul(k))
	next := c.Pos.Add(c.Vel.Mul(dt))
	lo, hi := w.limits(c, next.Y)
	next.X = clamp(next.X, lo, hi)
	if i := w.ScreenOf(next); i >= 0 {
		next.Y = math.Max(next.Y, w.Env.Screens[i].Bounds.MinY+c.Size(w.U).Y)
	}
	c.Pos = next
	if math.Abs(c.Vel.X) > 12*w.U {
		c.Facing = sign(c.Vel.X)
	}
	if dist < 16*w.U || c.Timer <= 0 {
		c.Vel = Vec2{c.Vel.X * 0.25, 60 * w.U}
		c.set(ActAirborne, 0)
	}
}

// checkStartle: a fast swipe of the pointer right past a creature makes it hop (or fly) away.
func (w *World) checkStartle() {
	if w.Cursor == nil || w.cursorSpeed < 2800*w.U || w.dragging != nil {
		return
	}
	cur := *w.Cursor
	for _, c := range w.Creatures {
		if !c.IsGrounded() || c.IsAsleep() || c.startleCool > 0 || c.job != jobNone || c.Act == ActPet {
			continue
		}
		center := c.Pos.Add(Vec2{0, -c.Size(w.U).Y * 0.4})
		if cur.Sub(center).Len() > 90*w.U {
			continue
		}
		c.startleCool = 6
		c.tend = nil
		away := -sign(cur.X - c.Pos.X)
		c.Facing = away
		if c.Species.Flies {
			w.startFlight(c, &cur)
		} else {
			c.Ground = 0
			c.Vel = Vec2{away * 200 * w.U, -460 * w.U}
			c.set(ActAirborne, 0)
		}
	}
}

// checkPetting: rubbing the pointer back and forth over a Gremlet pets it.
func (w *World) checkPetting(dt float64) {
	var hit *Creature
	if w.Cursor != nil && w.dragging == nil {
		hit = w.HitTest(*w.Cursor)
	}
	for _, c := range w.Creatures {
		if c != hit {
			c.hovering = false
			c.petTurns = 0
			continue
		}
		p := *w.Cursor
		if !c.hovering {
			c.hovering, c.lastHover, c.petDir, c.petTurns, c.petStart, c.petTravel = true, p, 0, 0, w.Clock, 0
			continue
		}
		dx := p.X - c.lastHover.X
		c.lastHover = p
		if math.Abs(dx) < 1 {
			if w.Clock-c.petStart > 2.5 {
				c.petTurns, c.petStart, c.petTravel = 0, w.Clock, 0
			}
			continue
		}
		c.petTravel += math.Abs(dx)
		if c.petDir != 0 && sign(dx) != c.petDir {
			c.petTurns++
		}
		c.petDir = sign(dx)
		if w.Clock-c.petStart > 2.5 {
			c.petTurns, c.petStart, c.petTravel = 0, w.Clock, 0
		}
		if c.petTurns >= 3 && c.petTravel > 40*w.U {
			c.petTurns, c.petStart, c.petTravel = 0, w.Clock, 0
			w.pet(c)
		}
	}
}

func (w *World) pet(c *Creature) {
	top := c.Pos.Add(Vec2{0, -c.Size(w.U).Y * 0.8})
	for i := 0; i < 2; i++ {
		w.emit("heart", top.Add(Vec2{(w.rng.Float64() - 0.5) * 30 * w.U, 0}), Vec2{(w.rng.Float64() - 0.5) * 30 * w.U, -50 * w.U}, 1.4)
	}
	if c.IsAsleep() || !c.IsGrounded() || c.job != jobNone {
		return // a sleepy smile; workers keep working
	}
	c.tend = nil
	c.hasTarget = false
	c.Energy = math.Min(1, c.Energy+0.1)
	c.set(ActPet, math.Max(1.6, c.animLength("pet")*2))
}

func (w *World) emit(kind string, p, v Vec2, life float64) {
	if len(w.Particles) > 80 {
		return
	}
	w.Particles = append(w.Particles, Particle{Kind: kind, Pos: p, Vel: v, Life: life})
}

func (w *World) updateParticles(dt float64) {
	out := w.Particles[:0]
	for _, p := range w.Particles {
		p.Age += dt
		if p.Age >= p.Life {
			continue
		}
		p.Vel.Y += p.Gravity * dt
		p.Pos = p.Pos.Add(p.Vel.Mul(dt))
		out = append(out, p)
	}
	w.Particles = out
}

// ambientFX: Z's while asleep, notes while dancing, sparkles while working, drops while watering, clippings while mowing.
func (w *World) ambientFX(c *Creature, dt float64) {
	c.fxTimer -= dt
	if c.fxTimer > 0 {
		return
	}
	sz := c.Size(w.U)
	head := c.Pos.Add(Vec2{c.Facing * sz.X * 0.15, -sz.Y * 0.75})
	switch {
	case c.Act == ActSleep:
		c.fxTimer = 1.3
		w.emit("z", head, Vec2{12 * w.U, -26 * w.U}, 2.2)
	case c.Act == ActDance:
		c.fxTimer = 0.7
		w.emit("note", head, Vec2{(w.rng.Float64() - 0.5) * 40 * w.U, -40 * w.U}, 1.4)
	case c.Act == ActWork:
		c.fxTimer = 0.45
		w.emit("spark", c.Pos.Add(Vec2{c.Facing * sz.X * 0.42, -sz.Y * 0.22}), Vec2{(w.rng.Float64() - 0.5) * 30 * w.U, -45 * w.U}, 0.7)
	case c.TendMode() == "water":
		c.fxTimer = 0.12
		p := Particle{Kind: "drop", Pos: c.Pos.Add(Vec2{c.Facing * sz.X * 0.4, -sz.Y * 0.3}), Vel: Vec2{c.Facing * 30 * w.U, 0}, Life: 0.5, Gravity: 500 * w.U}
		if len(w.Particles) < 80 {
			w.Particles = append(w.Particles, p)
		}
	case c.TendMode() == "mow":
		c.fxTimer = 0.18
		p := Particle{Kind: "clip", Pos: c.Pos.Add(Vec2{-c.Facing * sz.X * 0.2, -4 * w.U}), Vel: Vec2{-c.Facing * 60 * w.U, -90 * w.U}, Life: 0.6, Gravity: 400 * w.U}
		if len(w.Particles) < 80 {
			w.Particles = append(w.Particles, p)
		}
	case c.Act == ActDizzy:
		c.fxTimer = 0.4
		w.emit("star", head, Vec2{(w.rng.Float64() - 0.5) * 60 * w.U, -20 * w.U}, 0.8)
	default:
		c.fxTimer = 0.3
	}
}

// SetScale changes the DPI scale (the primary monitor's DPI changed).
func (w *World) SetScale(u float64) {
	if u <= 0 || u == w.U {
		return
	}
	w.U, w.Gravity, w.MaxFall = u, 2200*u, 2600*u
	w.surfaces = BuildSurfaces(w.Env, u)
}
