package sprite

import (
	"bytes"
	"image"
	"image/color"
	"image/png"
	"testing"

	"gremlets/assets"
)

func strip(n int) []byte {
	img := image.NewNRGBA(image.Rect(0, 0, 32*n, 32))
	for i := 0; i < n; i++ {
		// a 4×6 block standing on the bottom row, its top at row 26
		for y := 26; y < 32; y++ {
			for x := 14; x < 18; x++ {
				img.SetNRGBA(i*32+x, y, color.NRGBA{200, 100, 50, 255})
			}
		}
	}
	var b bytes.Buffer
	png.Encode(&b, img)
	return b.Bytes()
}

const arrayJSON = `{"frames":[
 {"filename":"a 0","duration":100,"frame":{"x":0,"y":0,"w":32,"h":32}},
 {"filename":"a 1","duration":200,"frame":{"x":32,"y":0,"w":32,"h":32}},
 {"filename":"a 2","duration":300,"frame":{"x":64,"y":0,"w":32,"h":32}}],
 "meta":{"frameTags":[{"name":"idle","from":0,"to":1,"direction":"forward"},{"name":"walk","from":0,"to":2,"direction":"pingpong"}]}}`

const hashJSON = `{"frames":{
 "a 2":{"duration":300,"frame":{"x":64,"y":0,"w":32,"h":32}},
 "a 0":{"duration":100,"frame":{"x":0,"y":0,"w":32,"h":32}},
 "a 1":{"duration":200,"frame":{"x":32,"y":0,"w":32,"h":32}}},
 "meta":{"frameTags":[{"name":"idle","from":0,"to":1,"direction":"reverse"}]}}`

func TestParseArrayAndTiming(t *testing.T) {
	s, err := ParseSheet(strip(3), []byte(arrayJSON))
	if err != nil {
		t.Fatal(err)
	}
	if len(s.Frames) != 3 || s.W != 32 || s.H != 32 {
		t.Fatalf("frames %d size %dx%d", len(s.Frames), s.W, s.H)
	}
	if s.HeadTop != 6 {
		t.Fatalf("head top %d, want 6", s.HeadTop)
	}
	if got := s.Length("idle"); got < 0.299 || got > 0.301 {
		t.Fatalf("idle length %v", got)
	}
	for _, c := range []struct {
		t    float64
		loop bool
		want int
	}{{0, true, 0}, {0.15, true, 1}, {0.31, true, 0}, {0.31, false, 1}} {
		if got := s.FrameAt("idle", c.t, c.loop); got != c.want {
			t.Errorf("FrameAt(idle, %v, %v) = %d, want %d", c.t, c.loop, got, c.want)
		}
	}
	// pingpong 0,1,2,1: at 0.65 s we are in the second "1"
	if got := s.FrameAt("walk", 0.65, true); got != 1 {
		t.Errorf("pingpong frame %d", got)
	}
	// Missing tags fall back.
	if s.Resolve("dance").Name == "" || s.Resolve("run").Name != "walk" {
		t.Errorf("fallbacks: %v %v", s.Resolve("dance"), s.Resolve("run"))
	}
	if !s.Opaque(0, 15, 30, 0) || s.Opaque(0, 2, 2, 1) || !s.Opaque(0, 13, 30, 1) {
		t.Error("opaque test")
	}
}

func TestParseHash(t *testing.T) {
	s, err := ParseSheet(strip(3), []byte(hashJSON))
	if err != nil {
		t.Fatal(err)
	}
	if s.Durations[0] != 0.1 || s.Durations[2] != 0.3 {
		t.Fatalf("hash frames out of order: %v", s.Durations)
	}
	if got := s.FrameAt("idle", 0.05, true); got != 1 {
		t.Fatalf("reverse tag starts at the last frame, got %d", got)
	}
}

func TestBadSheets(t *testing.T) {
	if _, err := ParseSheet(strip(1), []byte(`{"frames":[]}`)); err == nil {
		t.Error("no frames should fail")
	}
	if _, err := ParseSheet(strip(1), []byte(`{"frames":[{"duration":1,"frame":{"x":64,"y":0,"w":32,"h":32}}]}`)); err == nil {
		t.Error("frame outside the sheet should fail")
	}
}

func TestEmbeddedSpecies(t *testing.T) {
	all, err := LoadAll(assets.Species())
	if err != nil {
		t.Fatal(err)
	}
	if len(all) != 50 {
		t.Errorf("want the 50 free Gremlets, got %d", len(all))
	}
	for _, s := range all {
		if s.Family == "versiontwo" {
			t.Errorf("%s is Version Two", s.ID)
		}
		for _, tag := range []string{"idle", "walk", "jump", "fall", "land", "sleep", "react", "drag"} {
			if !s.Sheet.Has(tag) {
				t.Errorf("%s lacks %s", s.ID, tag)
			}
		}
		if s.Sheet.W != 32 || s.Sheet.H != 32 || s.Scale <= 0 || s.WalkSpeed <= 0 {
			t.Errorf("%s: odd sizes %dx%d scale %v speed %v", s.ID, s.Sheet.W, s.Sheet.H, s.Scale, s.WalkSpeed)
		}
	}
}
