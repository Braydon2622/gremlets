// Package aistats is "Strava for AI" on Windows: it counts what the AI tools on this PC did (Claude Code, Codex,
// local models) from their own logs, and sends the counts, sealed, to the paired iPhone. It is a port of the Mac's
// GremletsCore AIUsage*.swift and AIStatsRelay.swift: same rules, same JSON, same seal, so the phone reads a PC's
// note exactly like the Mac's. Counts only: no prompt text is kept or sent, just how many words it had.
package aistats

import (
	"fmt"
	"sort"
	"time"
)

// Source is an AI tool, by the raw value the phone knows it by.
type Source string

const (
	ClaudeCode Source = "claudeCode"
	Codex      Source = "codex"
	GeminiCLI  Source = "geminiCLI"
	ClaudeChat Source = "claudeChat"
	ChatGPT    Source = "chatgpt"
	Gemini     Source = "gemini"
	Grok       Source = "grok"
	Ollama     Source = "ollama"
)

// order is the phone's order for tools (AISource.allCases).
var order = []Source{ClaudeCode, Codex, GeminiCLI, ClaudeChat, ChatGPT, Gemini, Grok, Ollama}

func (s Source) rank() int {
	for i, o := range order {
		if o == s {
			return i
		}
	}
	return len(order)
}

// Name is what the tool is called in menus.
func (s Source) Name() string {
	switch s {
	case ClaudeCode:
		return "Claude Code"
	case Codex:
		return "Codex"
	case ClaudeChat:
		return "Claude.ai"
	case ChatGPT:
		return "ChatGPT"
	case Ollama:
		return "Local models"
	}
	return string(s)
}

// Kind of event.
type Kind int

const (
	Prompt  Kind = iota // you sent something: Words
	Reply               // the AI answered or did a step: tokens, Words back, Model
	Compute             // local model work: Seconds
)

// Event is one thing that happened in an AI tool.
type Event struct {
	Source  Source
	At      time.Time
	Session string
	Kind    Kind
	Words   int
	Input   int
	Output  int
	Cached  int
	Model   string
	Seconds float64
}

// Day is one tool's day. The JSON matches the phone's AIDay (every field present: the phone requires them).
type Day struct {
	Prompts        int            `json:"prompts"`
	WordsWritten   int            `json:"wordsWritten"`
	WordsBack      int            `json:"wordsBack"`
	Replies        int            `json:"replies"`
	InputTokens    int            `json:"inputTokens"`
	OutputTokens   int            `json:"outputTokens"`
	CachedTokens   int            `json:"cachedTokens"`
	Sessions       int            `json:"sessions"`
	ActiveSeconds  float64        `json:"activeSeconds"`
	WorkingSeconds float64        `json:"workingSeconds"`
	Models         map[string]int `json:"models"`
	Hours          []float64      `json:"hours"`
}

// NewDay is an empty day with its 24 hours.
func NewDay() Day { return Day{Models: map[string]int{}, Hours: make([]float64, 24)} }

// Tokens is input plus output (cached reads are counted apart).
func (d Day) Tokens() int { return d.InputTokens + d.OutputTokens }

// Plus adds two days.
func (d Day) Plus(b Day) Day {
	out := d
	out.Prompts += b.Prompts
	out.WordsWritten += b.WordsWritten
	out.WordsBack += b.WordsBack
	out.Replies += b.Replies
	out.InputTokens += b.InputTokens
	out.OutputTokens += b.OutputTokens
	out.CachedTokens += b.CachedTokens
	out.Sessions += b.Sessions
	out.ActiveSeconds += b.ActiveSeconds
	out.WorkingSeconds += b.WorkingSeconds
	out.Models = map[string]int{}
	for k, v := range d.Models {
		out.Models[k] += v
	}
	for k, v := range b.Models {
		out.Models[k] += v
	}
	out.Hours = make([]float64, 24)
	for i := 0; i < 24; i++ {
		if i < len(d.Hours) {
			out.Hours[i] += d.Hours[i]
		}
		if len(b.Hours) == 24 {
			out.Hours[i] += b.Hours[i]
		}
	}
	return out
}

// Tail is where a session left off, so logs can be read a little at a time and still add up.
type Tail struct {
	LastAt     time.Time  `json:"lastAt"`
	Day        string     `json:"day"`
	PromptAt   *time.Time `json:"promptAt,omitempty"`
	CreditedTo *time.Time `json:"creditedTo,omitempty"`
}

// Book is every day, every tool, on this computer.
type Book struct {
	Days  map[string]map[Source]*Day `json:"days"`
	Tails map[string]*Tail           `json:"tails"`
}

// NewBook is an empty book.
func NewBook() *Book { return &Book{Days: map[string]map[Source]*Day{}, Tails: map[string]*Tail{}} }

const (
	// SessionGap: a gap longer than this ends a stretch of being "on" an AI.
	SessionGap = 5 * time.Minute
	// StepGap: the longest gap between two steps of one turn (a reply, a tool finishing) that still counts as the
	// AI working: a long build fits; a reply hours later is you coming back, not work.
	StepGap = 15 * time.Minute
)

// Rules is bumped when the counting rules change, so each computer counts its logs again from the start.
const Rules = 2

// DayKey is "yyyy-MM-dd" in t's location.
func DayKey(t time.Time) string {
	return fmt.Sprintf("%04d-%02d-%02d", t.Year(), int(t.Month()), t.Day())
}

func (b *Book) day(k string, s Source) *Day {
	m := b.Days[k]
	if m == nil {
		m = map[Source]*Day{}
		b.Days[k] = m
	}
	d := m[s]
	if d == nil {
		nd := NewDay()
		d = &nd
		m[s] = d
	}
	return d
}

// Add adds events (in loc's time). Each session's events must arrive in time order.
func (b *Book) Add(events []Event, loc *time.Location) {
	var newest time.Time
	for _, e := range events {
		at := e.At.In(loc)
		if at.After(newest) {
			newest = at
		}
		key := string(e.Source) + "|" + e.Session
		k := DayKey(at)
		tail := b.Tails[key]
		if tail != nil && at.Before(tail.LastAt) {
			continue // already counted
		}
		d := b.day(k, e.Source)
		if tail == nil || tail.Day != k {
			d.Sessions++
		}
		switch e.Kind {
		case Prompt:
			d.Prompts++
			d.WordsWritten += e.Words
		case Reply:
			if e.Words > 0 {
				d.Replies++
			}
			d.InputTokens += e.Input
			d.OutputTokens += e.Output
			d.CachedTokens += e.Cached
			d.WordsBack += e.Words
			if e.Model != "" && e.Input+e.Output > 0 {
				d.Models[e.Model] += e.Input + e.Output
			}
		case Compute:
			d.WorkingSeconds += e.Seconds
			d.ActiveSeconds += e.Seconds
			if len(d.Hours) == 24 {
				d.Hours[at.Hour()] += e.Seconds
			}
			b.Tails[key] = &Tail{LastAt: at, Day: k}
			continue
		}
		// Time on it: every gap of five minutes or less; a new stretch starts with one minute.
		if tail != nil && at.Sub(tail.LastAt) <= SessionGap {
			b.credit(e.Source, tail.LastAt, at, false, loc)
		} else {
			b.credit(e.Source, at, at.Add(time.Minute), false, loc)
		}
		// Working: the whole turn, from your prompt through every reply and tool result that follows, step by step;
		// a step longer than StepGap is a pause, not work. No cap on the turn: a two-hour run is two hours.
		switch e.Kind {
		case Prompt:
			p := at
			if tail != nil {
				tail.PromptAt, tail.CreditedTo = &p, &p
			} else {
				tail = &Tail{LastAt: at, Day: k, PromptAt: &p, CreditedTo: &p}
			}
		case Reply:
			if tail != nil && tail.PromptAt != nil && tail.CreditedTo != nil && at.After(*tail.CreditedTo) {
				from := *tail.CreditedTo
				if at.Sub(from) <= StepGap {
					b.credit(e.Source, from, at, true, loc)
				}
				to := at
				tail.CreditedTo = &to
			}
		}
		if tail == nil {
			tail = &Tail{LastAt: at, Day: k}
		}
		tail.LastAt, tail.Day = at, k
		b.Tails[key] = tail
	}
	if !newest.IsZero() {
		cutoff := newest.Add(-48 * time.Hour)
		for k, t := range b.Tails {
			if !t.LastAt.After(cutoff) {
				delete(b.Tails, k)
			}
		}
	}
}

// credit spreads a stretch of time over the days and hours it covers.
func (b *Book) credit(s Source, from, to time.Time, working bool, loc *time.Location) {
	t := from.In(loc)
	to = to.In(loc)
	for t.Before(to) {
		hourStart := time.Date(t.Year(), t.Month(), t.Day(), t.Hour(), 0, 0, 0, loc)
		next := hourStart.Add(time.Hour)
		if to.Before(next) {
			next = to
		}
		secs := next.Sub(t).Seconds()
		d := b.day(DayKey(t), s)
		if working {
			d.WorkingSeconds += secs
		} else {
			d.ActiveSeconds += secs
			if len(d.Hours) == 24 {
				d.Hours[t.Hour()] += secs
			}
		}
		t = next
	}
}

// DayTotal is every tool on one day.
func (b *Book) DayTotal(key string) Day {
	out := NewDay()
	for _, d := range b.Days[key] {
		out = out.Plus(*d)
	}
	return out
}

// Total is every day, for one tool (or all when s is "").
func (b *Book) Total(s Source) Day {
	out := NewDay()
	for _, tools := range b.Days {
		for src, d := range tools {
			if s == "" || src == s {
				out = out.Plus(*d)
			}
		}
	}
	return out
}

// Sources are the tools with anything counted, in the phone's order.
func (b *Book) Sources() []Source {
	seen := map[Source]bool{}
	for _, tools := range b.Days {
		for s := range tools {
			seen[s] = true
		}
	}
	var out []Source
	for s := range seen {
		out = append(out, s)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].rank() < out[j].rank() })
	return out
}

// Streak is days in a row up to today (or yesterday, so it survives until you open an AI today).
func (b *Book) Streak(today time.Time) int {
	n := 0
	d := today
	if _, ok := b.Days[DayKey(d)]; !ok {
		d = d.AddDate(0, 0, -1)
	}
	for {
		if _, ok := b.Days[DayKey(d)]; !ok {
			return n
		}
		n++
		d = d.AddDate(0, 0, -1)
	}
}
