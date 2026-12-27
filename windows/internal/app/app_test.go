package app

import (
	"math/rand"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestSettingsRoundTrip(t *testing.T) {
	p := filepath.Join(t.TempDir(), "Gremlets", "settings.json")
	if s := LoadSettings(p); s.FirstRunDone || len(s.Out) != 0 {
		t.Fatalf("missing file should give defaults, got %+v", s)
	}
	in := Settings{Out: []string{"alpocco", "kindlet"}, Paused: true, FirstRunDone: true}
	if err := in.Save(p); err != nil {
		t.Fatal(err)
	}
	out := LoadSettings(p)
	if len(out.Out) != 2 || out.Out[1] != "kindlet" || !out.Paused || !out.FirstRunDone || out.Hidden {
		t.Fatalf("round trip: %+v", out)
	}
	os.WriteFile(p, []byte("{nope"), 0o644)
	if s := LoadSettings(p); s.FirstRunDone {
		t.Fatal("broken file should give defaults")
	}
}

func TestFirstRunPicksDistinct(t *testing.T) {
	ids := []string{"a", "b", "c", "d", "e"}
	got := FirstRun(ids, 3, rand.New(rand.NewSource(1)))
	if len(got) != 3 {
		t.Fatalf("want 3, got %v", got)
	}
	seen := map[string]bool{}
	for _, g := range got {
		if seen[g] {
			t.Fatalf("duplicate in %v", got)
		}
		seen[g] = true
	}
	if len(FirstRun(ids[:2], 3, rand.New(rand.NewSource(1)))) != 2 {
		t.Fatal("should cap at the number available")
	}
}

func TestClaudeActive(t *testing.T) {
	root := t.TempDir()
	dir := filepath.Join(root, "proj-a")
	os.MkdirAll(dir, 0o755)
	f := filepath.Join(dir, "session.jsonl")
	os.WriteFile(f, []byte("{}\n"), 0o644)
	other := filepath.Join(dir, "notes.txt")
	os.WriteFile(other, []byte("x"), 0o644)
	now := time.Now()
	if !ClaudeActive(root, 20*time.Second, now) {
		t.Fatal("fresh jsonl should count")
	}
	old := now.Add(-time.Minute)
	os.Chtimes(f, old, old)
	if ClaudeActive(root, 20*time.Second, now) {
		t.Fatal("old jsonl should not count (and .txt never does)")
	}
	if ClaudeActive(filepath.Join(root, "missing"), 20*time.Second, now) {
		t.Fatal("missing folder is not active")
	}
}
