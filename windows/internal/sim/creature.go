package sim

import (
	"math"

	"gremlets/internal/sprite"
)

// Activity is what a creature is doing right now.
type Activity int

const (
	ActIdle Activity = iota
	ActWalk
	ActChase
	ActAlert
	ActCrouch
	ActAirborne
	ActLand
	ActDizzy
	ActYawn
	ActSleep
	ActWake
	ActReact
	ActPet
	ActWave
	ActDance
	ActSpecial
	ActFly
	ActDragged
	ActTend
	ActWork
)

var activityNames = [...]string{"idle", "walk", "chase", "alert", "crouch", "airborne", "land", "dizzy", "yawn", "sleep",
	"wake", "react", "pet", "wave", "dance", "special", "fly", "dragged", "tend", "work"}

func (a Activity) String() string { return activityNames[a] }

type tendMode int

const (
	tendWater tendMode = iota
	tendPlant
	tendMow
)

type tendTask struct {
	mode    tendMode
	x       float64
	screen  int
	flower  int // index for water
	arrived bool
}

type jobPhase int

const (
	jobNone jobPhase = iota
	jobTravel
	jobWorking
)

// Creature is one Gremlet.
type Creature struct {
	ID      int
	Species *sprite.Species
	Pos     Vec2 // middle of the feet
	Vel     Vec2
	Facing  float64 // +1 right, -1 left
	Act     Activity
	Timer   float64
	// AnimTime is seconds into the current activity's animation.
	AnimTime float64
	Variant  string // idle or look, while idle
	Ground   int64  // owner of the surface it stands on; 0 in the air
	Energy   float64

	prevPos     Vec2
	edgeDecided bool
	hasTarget   bool
	napAfter    bool
	soft        bool
	targetX     float64
	flyTarget   Vec2
	pending     Vec2
	ignoreOwner int64
	ignoreUntil float64
	tend        *tendTask
	job         jobPhase
	jobScreen   int
	lastGreet   map[int]float64
	fxTimer     float64
	startleCool float64
	dragOffset  Vec2

	// stroking (petting) detection
	petDir    float64
	petTurns  int
	petStart  float64
	petTravel float64
	lastHover Vec2
	hovering  bool
}

// PixelSize is how many screen pixels one sprite pixel takes at DPI scale u.
func (c *Creature) PixelSize(u float64) int {
	p := int(math.Round(c.Species.Scale * u))
	if p < 1 {
		p = 1
	}
	return p
}

// Size is the drawn size in screen pixels.
func (c *Creature) Size(u float64) Vec2 {
	p := float64(c.PixelSize(u))
	return Vec2{float64(c.Species.Sheet.W) * p, float64(c.Species.Sheet.H) * p}
}

// Rect is where the sprite is drawn.
func (c *Creature) Rect(u float64) Rect {
	sz := c.Size(u)
	x0 := math.Round(c.Pos.X - sz.X/2)
	y0 := math.Round(c.Pos.Y) - sz.Y
	return Rect{x0, y0, x0 + sz.X, y0 + sz.Y}
}

// IsGrounded reports whether it stands on something.
func (c *Creature) IsGrounded() bool { return c.Ground != 0 }

// IsAsleep reports whether it's sleeping.
func (c *Creature) IsAsleep() bool { return c.Act == ActSleep }

// Animation is the tag to play and whether it loops.
func (c *Creature) Animation() (string, bool) {
	switch c.Act {
	case ActIdle:
		if c.Variant != "" {
			return c.Variant, true
		}
		return "idle", true
	case ActWalk:
		return "walk", true
	case ActChase:
		return "run", true
	case ActAlert:
		return "alert", false
	case ActCrouch:
		return "crouch", false
	case ActAirborne:
		if c.Vel.Y < 0 {
			return "jump", true
		}
		return "fall", true
	case ActLand:
		return "land", false
	case ActDizzy:
		return "dizzy", true
	case ActYawn:
		return "yawn", false
	case ActSleep:
		return "sleep", true
	case ActWake:
		return "wake", false
	case ActReact:
		return "react", false
	case ActPet:
		return "pet", true
	case ActWave:
		return "wave", true
	case ActDance:
		return "dance", true
	case ActSpecial:
		return "special", false
	case ActFly:
		return "fly", true
	case ActDragged:
		return "drag", true
	case ActTend:
		if c.tend != nil && c.tend.mode == tendMow {
			return "walk", true
		}
		if c.tend != nil && !c.tend.arrived {
			return "walk", true
		}
		return "crouch", true
	case ActWork:
		return "idle", true
	}
	return "idle", true
}

// Frame is the sprite frame to draw now.
func (c *Creature) Frame() int {
	name, loop := c.Animation()
	return c.Species.Sheet.FrameAt(name, c.AnimTime, loop)
}

// TendMode returns "water", "plant", "mow" or "" for the renderer's props.
func (c *Creature) TendMode() string {
	if c.Act != ActTend || c.tend == nil || !c.tend.arrived {
		return ""
	}
	return [...]string{"water", "plant", "mow"}[c.tend.mode]
}

func (c *Creature) set(a Activity, d float64) {
	if c.Act != a {
		c.AnimTime = 0
	}
	c.Act = a
	c.Timer = d
}

func (c *Creature) animLength(name string) float64 { return c.Species.Sheet.Length(name) }
