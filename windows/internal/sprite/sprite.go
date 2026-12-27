// Package sprite reads Gremlet species: an Aseprite sprite sheet (horizontal strip PNG + JSON with frameTags)
// and species.json. It has no platform code.
package sprite

import (
	"bytes"
	"encoding/json"
	"fmt"
	"image"
	"image/draw"
	"image/png"
	"io/fs"
	"path"
	"sort"
	"strings"
)

// Tag is a named animation: frames From..To inclusive.
type Tag struct {
	Name      string
	From, To  int
	Direction string // forward, reverse, pingpong
}

// Sheet holds the frames of one species, each an NRGBA image (straight alpha).
type Sheet struct {
	Frames    []*image.NRGBA
	Durations []float64 // seconds per frame
	Tags      map[string]Tag
	W, H      int
	// HeadTop is how many sprite pixels above the feet the top of the idle frame is.
	HeadTop int
}

// Species is one kind of Gremlet.
type Species struct {
	ID          string
	Name        string
	Family      string
	Description string
	Scale       float64
	WalkSpeed   float64 // points per second (at scale 1 DPI)
	JumpPower   float64
	Sleepiness  float64
	Flies       bool
	Floats      bool
	Special     string
	Sheet       *Sheet
}

type info struct {
	Name        string   `json:"name"`
	Family      string   `json:"family"`
	Description string   `json:"description"`
	Scale       *float64 `json:"scale"`
	WalkSpeed   *float64 `json:"walkSpeed"`
	JumpPower   *float64 `json:"jumpPower"`
	Sleepiness  *float64 `json:"sleepiness"`
	Flies       bool     `json:"flies"`
	Floats      bool     `json:"floats"`
	Special     string   `json:"special"`
}

type asepriteFrame struct {
	Filename string `json:"filename"`
	Duration int    `json:"duration"`
	Frame    struct {
		X, Y, W, H int
	} `json:"frame"`
}

type asepriteSheet struct {
	Frames json.RawMessage `json:"frames"`
	Meta   struct {
		FrameTags []struct {
			Name      string `json:"name"`
			From      int    `json:"from"`
			To        int    `json:"to"`
			Direction string `json:"direction"`
		} `json:"frameTags"`
	} `json:"meta"`
}

// ParseSheet builds a Sheet from the PNG bytes and the Aseprite JSON bytes. Frames may be an array or a hash.
func ParseSheet(pngData, jsonData []byte) (*Sheet, error) {
	img, err := png.Decode(bytes.NewReader(pngData))
	if err != nil {
		return nil, fmt.Errorf("sheet png: %w", err)
	}
	var a asepriteSheet
	if err := json.Unmarshal(jsonData, &a); err != nil {
		return nil, fmt.Errorf("sheet json: %w", err)
	}
	var frames []asepriteFrame
	trimmed := bytes.TrimSpace(a.Frames)
	switch {
	case len(trimmed) > 0 && trimmed[0] == '[':
		if err := json.Unmarshal(trimmed, &frames); err != nil {
			return nil, fmt.Errorf("frames: %w", err)
		}
	case len(trimmed) > 0 && trimmed[0] == '{':
		var m map[string]asepriteFrame
		if err := json.Unmarshal(trimmed, &m); err != nil {
			return nil, fmt.Errorf("frames: %w", err)
		}
		for k, f := range m {
			f.Filename = k
			frames = append(frames, f)
		}
		// A hash has no order: a horizontal strip goes left to right.
		sort.Slice(frames, func(i, j int) bool {
			if frames[i].Frame.Y != frames[j].Frame.Y {
				return frames[i].Frame.Y < frames[j].Frame.Y
			}
			return frames[i].Frame.X < frames[j].Frame.X
		})
	default:
		return nil, fmt.Errorf("sheet json has no frames")
	}
	if len(frames) == 0 {
		return nil, fmt.Errorf("sheet json has no frames")
	}
	s := &Sheet{Tags: map[string]Tag{}}
	for _, f := range frames {
		r := image.Rect(f.Frame.X, f.Frame.Y, f.Frame.X+f.Frame.W, f.Frame.Y+f.Frame.H)
		if !r.In(img.Bounds()) {
			return nil, fmt.Errorf("frame %q outside the sheet", f.Filename)
		}
		fr := image.NewNRGBA(image.Rect(0, 0, f.Frame.W, f.Frame.H))
		draw.Draw(fr, fr.Bounds(), img, r.Min, draw.Src)
		s.Frames = append(s.Frames, fr)
		d := float64(f.Duration) / 1000
		if d <= 0 {
			d = 0.1
		}
		s.Durations = append(s.Durations, d)
		if f.Frame.W > s.W {
			s.W = f.Frame.W
		}
		if f.Frame.H > s.H {
			s.H = f.Frame.H
		}
	}
	for _, t := range a.Meta.FrameTags {
		if t.From < 0 || t.To >= len(s.Frames) || t.From > t.To {
			continue
		}
		s.Tags[t.Name] = Tag{Name: t.Name, From: t.From, To: t.To, Direction: t.Direction}
	}
	if _, ok := s.Tags["idle"]; !ok {
		s.Tags["idle"] = Tag{Name: "idle", From: 0, To: 0, Direction: "forward"}
	}
	s.HeadTop = s.H - topRow(s.Frames[s.Tags["idle"].From])
	return s, nil
}

func topRow(img *image.NRGBA) int {
	b := img.Bounds()
	for y := b.Min.Y; y < b.Max.Y; y++ {
		for x := b.Min.X; x < b.Max.X; x++ {
			if img.NRGBAAt(x, y).A > 0 {
				return y
			}
		}
	}
	return b.Max.Y
}

// Has reports whether the sheet has a tag.
func (s *Sheet) Has(name string) bool { _, ok := s.Tags[name]; return ok }

// Resolve returns the tag to use for an animation name, falling back to sensible stand-ins.
func (s *Sheet) Resolve(name string) Tag {
	if t, ok := s.Tags[name]; ok {
		return t
	}
	fallbacks := map[string][]string{
		"run": {"walk"}, "look": {"idle"}, "crouch": {"land", "idle"}, "fly": {"jump", "fall"},
		"dizzy": {"react"}, "yawn": {"idle"}, "wake": {"react", "idle"}, "pet": {"react"},
		"dance": {"special", "react"}, "wave": {"react"}, "alert": {"react"}, "special": {"react"},
		"fall": {"jump"}, "jump": {"fall", "idle"}, "land": {"idle"}, "sleep": {"idle"},
		"drag": {"fall", "react"}, "react": {"idle"}, "walk": {"idle"},
	}
	for _, f := range fallbacks[name] {
		if t, ok := s.Tags[f]; ok {
			return t
		}
	}
	return s.Tags["idle"]
}

// Length is one play-through of a tag in seconds.
func (s *Sheet) Length(name string) float64 {
	t := s.Resolve(name)
	sum := 0.0
	for i := t.From; i <= t.To; i++ {
		sum += s.Durations[i]
	}
	return sum
}

// FrameAt returns the frame index of tag `name` after `t` seconds. With loop=false it holds the last frame.
func (s *Sheet) FrameAt(name string, t float64, loop bool) int {
	tag := s.Resolve(name)
	seq := make([]int, 0, tag.To-tag.From+1)
	for i := tag.From; i <= tag.To; i++ {
		seq = append(seq, i)
	}
	switch tag.Direction {
	case "reverse":
		for i, j := 0, len(seq)-1; i < j; i, j = i+1, j-1 {
			seq[i], seq[j] = seq[j], seq[i]
		}
	case "pingpong":
		for i := len(seq) - 2; i > 0; i-- {
			seq = append(seq, seq[i])
		}
	}
	total := 0.0
	for _, f := range seq {
		total += s.Durations[f]
	}
	if total <= 0 {
		return seq[0]
	}
	if t < 0 {
		t = 0
	}
	if loop {
		for t >= total {
			t -= total
		}
	} else if t >= total {
		return seq[len(seq)-1]
	}
	for _, f := range seq {
		if t < s.Durations[f] {
			return f
		}
		t -= s.Durations[f]
	}
	return seq[len(seq)-1]
}

// Opaque reports whether sprite pixel (x, y) of frame f has any alpha, with `slack` pixels of tolerance.
func (s *Sheet) Opaque(f, x, y, slack int) bool {
	img := s.Frames[f]
	b := img.Bounds()
	for dy := -slack; dy <= slack; dy++ {
		for dx := -slack; dx <= slack; dx++ {
			px, py := x+dx, y+dy
			if px < b.Min.X || py < b.Min.Y || px >= b.Max.X || py >= b.Max.Y {
				continue
			}
			if img.Pix[img.PixOffset(px, py)+3] > 40 {
				return true
			}
		}
	}
	return false
}

// LoadSpecies reads species/<id>/ from fsys.
func LoadSpecies(fsys fs.FS, id string) (*Species, error) {
	pngData, err := fs.ReadFile(fsys, path.Join(id, "sheet.png"))
	if err != nil {
		return nil, err
	}
	jsonData, err := fs.ReadFile(fsys, path.Join(id, "sheet.json"))
	if err != nil {
		return nil, err
	}
	sheet, err := ParseSheet(pngData, jsonData)
	if err != nil {
		return nil, fmt.Errorf("%s: %w", id, err)
	}
	sp := &Species{ID: id, Name: titleCase(id), Family: "animal", Scale: 3, WalkSpeed: 55, JumpPower: 1, Sleepiness: 1, Sheet: sheet}
	if raw, err := fs.ReadFile(fsys, path.Join(id, "species.json")); err == nil {
		var in info
		if err := json.Unmarshal(raw, &in); err != nil {
			return nil, fmt.Errorf("%s species.json: %w", id, err)
		}
		if in.Name != "" {
			sp.Name = in.Name
		}
		if in.Family != "" {
			sp.Family = in.Family
		}
		sp.Description = in.Description
		if in.Scale != nil && *in.Scale > 0 {
			sp.Scale = *in.Scale
		}
		if in.WalkSpeed != nil && *in.WalkSpeed > 0 {
			sp.WalkSpeed = *in.WalkSpeed
		}
		if in.JumpPower != nil && *in.JumpPower > 0 {
			sp.JumpPower = *in.JumpPower
		}
		if in.Sleepiness != nil && *in.Sleepiness > 0 {
			sp.Sleepiness = *in.Sleepiness
		}
		sp.Flies, sp.Floats, sp.Special = in.Flies, in.Floats, in.Special
	}
	return sp, nil
}

// LoadAll reads every species folder in fsys, skipping the Version Two family. Sorted by name.
func LoadAll(fsys fs.FS) ([]*Species, error) {
	entries, err := fs.ReadDir(fsys, ".")
	if err != nil {
		return nil, err
	}
	var out []*Species
	for _, e := range entries {
		if !e.IsDir() {
			continue
		}
		sp, err := LoadSpecies(fsys, e.Name())
		if err != nil {
			return nil, err
		}
		if sp.Family == "versiontwo" {
			continue
		}
		out = append(out, sp)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Name < out[j].Name })
	return out, nil
}

func titleCase(s string) string {
	if s == "" {
		return s
	}
	return strings.ToUpper(s[:1]) + s[1:]
}
