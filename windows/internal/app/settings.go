// Package app holds the platform-independent parts of the Windows app: settings and the Claude Code watcher.
package app

import (
	"encoding/json"
	"errors"
	"io/fs"
	"math/rand"
	"os"
	"path/filepath"
	"time"

	"gremlets/internal/aistats"
)

// Settings is what's kept between runs, in %APPDATA%\Gremlets\settings.json.
type Settings struct {
	Out    []string `json:"out"`    // species IDs of the Gremlets that are out
	Paused bool     `json:"paused"` // simulation frozen
	Hidden bool     `json:"hidden"` // overlay hidden (Ctrl+Alt+G)
	// FirstRunDone is set once the starting Gremlets have been picked, so an empty list stays empty.
	FirstRunDone bool `json:"firstRunDone"`
	// Phone is the iPhone link (the code the Mac or the phone shows); nil until it's pasted in.
	Phone *aistats.Pairing `json:"phone,omitempty"`
	// ComputerID tells this PC apart on the phone's Computers screen.
	ComputerID string `json:"computerId,omitempty"`
}

// LoadSettings reads the file; a missing or broken file gives defaults.
func LoadSettings(path string) Settings {
	var s Settings
	raw, err := os.ReadFile(path)
	if err != nil {
		return s
	}
	if json.Unmarshal(raw, &s) != nil {
		return Settings{}
	}
	return s
}

// Save writes the file atomically (temp file, then rename).
func (s Settings) Save(path string) error {
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		return err
	}
	raw, err := json.MarshalIndent(s, "", "  ")
	if err != nil {
		return err
	}
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, raw, 0o644); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}

// FirstRun picks n distinct random species IDs for a first start.
func FirstRun(ids []string, n int, rng *rand.Rand) []string {
	p := rng.Perm(len(ids))
	var out []string
	for _, i := range p {
		if len(out) == n {
			break
		}
		out = append(out, ids[i])
	}
	return out
}

// ClaudeActive reports whether any *.jsonl file under root was modified within `within` of now. This is how the
// app knows Claude Code is working: it only looks at file times. (The AI stats read the logs, counting only.)
func ClaudeActive(root string, within time.Duration, now time.Time) bool {
	found := false
	errStop := errors.New("found")
	_ = filepath.WalkDir(root, func(path string, d fs.DirEntry, err error) error {
		if err != nil {
			if d != nil && d.IsDir() {
				return fs.SkipDir
			}
			return nil
		}
		if d.IsDir() || filepath.Ext(path) != ".jsonl" {
			return nil
		}
		info, err := d.Info()
		if err != nil {
			return nil
		}
		if now.Sub(info.ModTime()) <= within {
			found = true
			return errStop
		}
		return nil
	})
	return found
}
