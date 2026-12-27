package aistats

import (
	"encoding/json"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"
)

// State is what the scanner keeps between runs (%APPDATA%\Gremlets\ai-usage.json).
type State struct {
	Book *Book `json:"book"`
	// Offsets: file path → bytes already read.
	Offsets map[string]int64 `json:"offsets"`
	// LastIDs: file path → the last Claude Code assistant message id.
	LastIDs map[string]string `json:"lastIDs"`
	// Models: file path → the model a Codex session was on.
	Models map[string]string `json:"models"`
	// SkippedCompressed: Codex .jsonl.zst logs (not read on Windows yet).
	SkippedCompressed int       `json:"skippedCompressed"`
	LastScan          time.Time `json:"lastScan"`
	// Rules the book was counted with (aistats.Rules); an older book is counted again.
	Rules int `json:"rules"`
}

// Paths says where each tool keeps its logs.
type Paths struct {
	ClaudeProjects string   // ~/.claude/projects
	CodexSessions  string   // ~/.codex/sessions
	OllamaLogs     []string // server.log candidates
	GeminiTmp      string   // ~/.gemini/tmp (Gemini CLI chats)
	LMStudio       []string // LM Studio conversation folders
}

// DefaultPaths are the usual places under a home folder; localAppData adds Ollama's Windows log.
func DefaultPaths(home, localAppData string) Paths {
	p := Paths{
		ClaudeProjects: filepath.Join(home, ".claude", "projects"),
		CodexSessions:  filepath.Join(home, ".codex", "sessions"),
		OllamaLogs:     []string{filepath.Join(home, ".ollama", "logs", "server.log")},
		GeminiTmp:      filepath.Join(home, ".gemini", "tmp"),
		LMStudio:       []string{filepath.Join(home, ".lmstudio", "conversations"), filepath.Join(home, ".cache", "lm-studio", "conversations")},
	}
	if localAppData != "" {
		p.OllamaLogs = append([]string{filepath.Join(localAppData, "Ollama", "server.log")}, p.OllamaLogs...)
	}
	return p
}

// Scanner reads the logs into a Book, a little at a time: it remembers how far it got in every file.
type Scanner struct {
	State     State
	paths     Paths
	statePath string
	loc       *time.Location
}

// NewScanner loads the saved state (if any). statePath "" keeps nothing on disk.
func NewScanner(paths Paths, statePath string, loc *time.Location) *Scanner {
	s := &Scanner{paths: paths, statePath: statePath, loc: loc}
	if statePath != "" {
		if raw, err := os.ReadFile(statePath); err == nil {
			_ = json.Unmarshal(raw, &s.State)
		}
	}
	if s.State.Book == nil || s.State.Rules < Rules {
		// New, or counted with older rules: start over (the logs are all still there).
		s.State = State{Book: NewBook(), Rules: Rules}
	}
	if s.State.Book.Days == nil {
		s.State.Book.Days = map[string]map[Source]*Day{}
	}
	if s.State.Book.Tails == nil {
		s.State.Book.Tails = map[string]*Tail{}
	}
	for _, tools := range s.State.Book.Days {
		for _, d := range tools {
			if d.Models == nil {
				d.Models = map[string]int{}
			}
			if len(d.Hours) != 24 {
				d.Hours = make([]float64, 24)
			}
		}
	}
	if s.State.Offsets == nil {
		s.State.Offsets = map[string]int64{}
	}
	if s.State.LastIDs == nil {
		s.State.LastIDs = map[string]string{}
	}
	if s.State.Models == nil {
		s.State.Models = map[string]string{}
	}
	return s
}

// Save writes the state atomically.
func (s *Scanner) Save() error {
	if s.statePath == "" {
		return nil
	}
	raw, err := json.Marshal(s.State)
	if err != nil {
		return err
	}
	if err := os.MkdirAll(filepath.Dir(s.statePath), 0o755); err != nil {
		return err
	}
	tmp := s.statePath + ".tmp"
	if err := os.WriteFile(tmp, raw, 0o644); err != nil {
		return err
	}
	return os.Rename(tmp, s.statePath)
}

// Scan reads everything new. It returns true when something was counted.
func (s *Scanner) Scan(now time.Time) bool {
	before, _ := json.Marshal(s.State.Book.Days)
	b := s.State.Book
	for _, f := range files(s.paths.ClaudeProjects, ".jsonl") {
		lines := s.newLines(f)
		if len(lines) == 0 {
			continue
		}
		last := s.State.LastIDs[f]
		session := strings.TrimSuffix(filepath.Base(f), ".jsonl")
		b.Add(ClaudeCodeEvents(lines, session, &last), s.loc)
		s.State.LastIDs[f] = last
	}
	for _, f := range files(s.paths.CodexSessions, ".jsonl") {
		lines := s.newLines(f)
		if len(lines) == 0 {
			continue
		}
		model := s.State.Models[f]
		b.Add(CodexEvents(lines, strings.TrimSuffix(filepath.Base(f), ".jsonl"), &model), s.loc)
		s.State.Models[f] = model
	}
	s.State.SkippedCompressed = len(files(s.paths.CodexSessions, ".jsonl.zst"))
	for _, f := range s.paths.OllamaLogs {
		if _, err := os.Stat(f); err != nil {
			continue
		}
		if lines := s.newLines(f); len(lines) > 0 {
			b.Add(OllamaEvents(lines, s.loc), s.loc)
		}
	}
	for _, f := range files(s.paths.GeminiTmp, ".json") {
		if !strings.Contains(filepath.ToSlash(f), "/chats/") {
			continue
		}
		s.rescanWhole(f, func(data []byte, skip int, _ time.Time) ([]Event, int) {
			return GeminiCLIEvents(data, strings.TrimSuffix(filepath.Base(f), ".json"), skip)
		})
	}
	for _, root := range s.paths.LMStudio {
		for _, f := range files(root, ".json") {
			s.rescanWhole(f, func(data []byte, skip int, mod time.Time) ([]Event, int) {
				return LMStudioEvents(data, strings.TrimSuffix(filepath.Base(f), ".json"), skip, mod)
			})
		}
	}
	s.State.LastScan = now
	after, _ := json.Marshal(b.Days)
	changed := string(before) != string(after)
	if changed {
		_ = s.Save()
	}
	return changed
}

// files lists the files under root ending in ext, skipping hidden names, sorted.
func files(root, ext string) []string {
	if root == "" {
		return nil
	}
	var out []string
	_ = filepath.WalkDir(root, func(path string, d fs.DirEntry, err error) error {
		if err != nil {
			if d != nil && d.IsDir() {
				return fs.SkipDir
			}
			return nil
		}
		name := d.Name()
		if strings.HasPrefix(name, ".") && path != root {
			if d.IsDir() {
				return fs.SkipDir
			}
			return nil
		}
		if d.IsDir() || !strings.HasSuffix(name, ext) {
			return nil
		}
		if ext == ".jsonl" && strings.HasSuffix(name, ".jsonl.zst") {
			return nil
		}
		out = append(out, path)
		return nil
	})
	sort.Strings(out)
	return out
}

// newLines returns whole lines added since the last read (a half-written last line waits for the next scan).
func (s *Scanner) newLines(f string) []string {
	info, err := os.Stat(f)
	if err != nil {
		return nil
	}
	size := info.Size()
	from := s.State.Offsets[f]
	if size < from {
		from = 0 // rewritten: start over (events already counted are skipped by time)
	}
	if size <= from {
		return nil
	}
	h, err := os.Open(f)
	if err != nil {
		return nil
	}
	defer h.Close()
	if _, err := h.Seek(from, io.SeekStart); err != nil {
		return nil
	}
	data, err := io.ReadAll(io.LimitReader(h, size-from))
	if err != nil {
		return nil
	}
	last := strings.LastIndexByte(string(data), '\n')
	if last < 0 {
		return nil
	}
	chunk := data[:last+1]
	s.State.Offsets[f] = from + int64(len(chunk))
	var out []string
	for _, l := range strings.Split(string(chunk), "\n") {
		l = strings.TrimRight(l, "\r")
		if l != "" {
			out = append(out, l)
		}
	}
	return out
}

// rescanWhole reads a file again when its size changed (Gemini CLI and LM Studio rewrite theirs whole), counting only
// the messages past the ones already counted.
func (s *Scanner) rescanWhole(f string, read func(data []byte, skip int, mod time.Time) ([]Event, int)) {
	st, err := os.Stat(f)
	if err != nil || s.State.Offsets[f+"#size"] == st.Size() {
		return
	}
	data, err := os.ReadFile(f)
	if err != nil {
		return
	}
	skip := int(s.State.Offsets[f])
	evs, count := read(data, skip, st.ModTime())
	if count >= skip {
		sort.SliceStable(evs, func(i, j int) bool { return evs[i].At.Before(evs[j].At) })
		s.State.Book.Add(evs, s.loc)
	}
	s.State.Offsets[f] = int64(count)
	s.State.Offsets[f+"#size"] = st.Size()
}
