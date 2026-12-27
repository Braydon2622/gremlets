package aistats

import (
	"encoding/json"
	"strings"
	"testing"
	"time"
)

var utc = time.UTC

func at(s string) time.Time { t, _ := time.Parse(time.RFC3339, s); return t }

func TestParsePairing(t *testing.T) {
	for _, in := range []string{"testroom1234-abcdefghijkmnpqrstuv", "  Gremlets code: testroom1234-abcdefghijkmnpqrstuv\n",
		"gremlets://widget?room=testroom1234#k=abcdefghijkmnpqrstuv"} {
		p, ok := ParsePairing(in)
		if !ok || p.Room != "testroom1234" || p.Secret != "abcdefghijkmnpqrstuv" {
			t.Errorf("%q → %+v %v", in, p, ok)
		}
	}
	for _, in := range []string{"", "short-abc", "nodash", "testroom1234-short"} {
		if _, ok := ParsePairing(in); ok {
			t.Errorf("%q should not parse", in)
		}
	}
}

func TestSealRoundTrip(t *testing.T) {
	p := Pairing{Room: "testroom1234", Secret: "abcdefghijkmnpqrstuv"}
	env, err := p.Seal([]byte("hello"))
	if err != nil {
		t.Fatal(err)
	}
	got, err := p.Open(env)
	if err != nil || string(got) != "hello" {
		t.Fatalf("open: %q %v", got, err)
	}
	other := Pairing{Room: "otherroom123", Secret: p.Secret}
	if _, err := other.Open(env); err == nil {
		t.Fatal("a note must not open in another room")
	}
}

func TestBookTimes(t *testing.T) {
	b := NewBook()
	b.Add([]Event{
		{Source: ClaudeCode, At: at("2026-12-15T10:00:00Z"), Session: "s", Kind: Prompt, Words: 3},
		{Source: ClaudeCode, At: at("2026-12-15T10:02:00Z"), Session: "s", Kind: Reply, Input: 100, Output: 50, Words: 4, Model: "m"},
		{Source: ClaudeCode, At: at("2026-12-15T10:20:00Z"), Session: "s", Kind: Prompt, Words: 2},
	}, utc)
	d := b.DayTotal("2026-12-15")
	if d.Prompts != 2 || d.WordsWritten != 5 || d.Tokens() != 150 || d.Replies != 1 || d.Sessions != 1 {
		t.Fatalf("counts: %+v", d)
	}
	// on it: 1 min start + 2 min gap, then a new stretch of 1 min; working: prompt to reply, 2 min.
	if d.ActiveSeconds != 240 || d.WorkingSeconds != 120 || d.Models["m"] != 150 {
		t.Fatalf("times: active %v working %v", d.ActiveSeconds, d.WorkingSeconds)
	}
	// Reading the same events again changes nothing.
	b.Add([]Event{{Source: ClaudeCode, At: at("2026-12-15T10:02:00Z"), Session: "s", Kind: Reply, Input: 100}}, utc)
	if b.DayTotal("2026-12-15").Tokens() != 150 {
		t.Fatal("an old event was counted twice")
	}
	if b.Streak(at("2026-12-16T09:00:00Z")) != 1 {
		t.Fatal("streak should survive until the next day ends")
	}
}

func TestReaders(t *testing.T) {
	last := ""
	cc := ClaudeCodeEvents([]string{
		`{"type":"user","timestamp":"2026-12-15T10:00:00.123Z","message":{"role":"user","content":"fix the bug please"}}`,
		`{"type":"user","timestamp":"2026-12-15T10:00:01Z","message":{"content":[{"type":"tool_result","content":"x"}]}}`,
		`{"type":"assistant","timestamp":"2026-12-15T10:00:05Z","message":{"id":"a","model":"opus","content":[{"type":"text","text":"on it"}],"usage":{"input_tokens":10,"cache_creation_input_tokens":5,"output_tokens":7,"cache_read_input_tokens":100}}}`,
		`{"type":"assistant","timestamp":"2026-12-15T10:00:06Z","message":{"id":"a","model":"opus","content":[{"type":"tool_use"}],"usage":{"input_tokens":10,"output_tokens":7}}}`,
	}, "s", &last)
	if len(cc) != 4 || cc[0].Words != 4 || cc[1].Kind != Reply || cc[1].Words != 0 || cc[2].Input != 15 || cc[2].Cached != 100 || cc[3].Input != 0 {
		t.Fatalf("claude code: %+v", cc)
	}
	model := ""
	cx := CodexEvents([]string{
		`{"timestamp":"2026-12-15T10:00:00Z","type":"turn_context","payload":{"model":"gpt-6"}}`,
		`{"timestamp":"2026-12-15T10:00:01Z","type":"event_msg","payload":{"type":"user_message","message":"hello there"}}`,
		`{"timestamp":"2026-12-15T10:00:09Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":50,"cached_input_tokens":20,"output_tokens":5,"reasoning_output_tokens":3}}}}`,
	}, "r", &model)
	if len(cx) != 2 || cx[1].Input != 30 || cx[1].Output != 8 || cx[1].Model != "gpt-6" {
		t.Fatalf("codex: %+v", cx)
	}
	ol := OllamaEvents([]string{`[GIN] 2026/12/15 - 10:22:33 | 200 |  1m2.5s |  127.0.0.1 | POST  "/api/chat"`,
		`[GIN] 2026/12/15 - 10:22:40 | 200 |  1ms |  127.0.0.1 | GET  "/api/tags"`}, utc)
	if len(ol) != 2 || ol[1].Seconds != 62.5 {
		t.Fatalf("ollama: %+v", ol)
	}
}

func TestRelayDataFitsAndDecodes(t *testing.T) {
	b := NewBook()
	var evs []Event
	for i := 0; i < 40; i++ {
		evs = append(evs, Event{Source: ClaudeCode, At: at("2026-12-15T10:00:00Z").Add(time.Duration(i) * time.Minute), Session: "s",
			Kind: Reply, Input: 10, Output: 1, Model: strings.Repeat("model-name-", 3) + string(rune('a'+i%26))})
	}
	b.Add(evs, utc)
	n := MakeNote(b, Computer{ID: "x", Name: strings.Repeat("Long PC name ", 40), Model: "Windows"}, at("2026-12-15T12:00:00Z"))
	d, err := n.RelayData(MaxRelayBytes)
	if err != nil || len(d) > MaxRelayBytes+600 {
		t.Fatalf("relay data %d bytes, %v", len(d), err)
	}
	var env struct {
		Type string          `json:"type"`
		Note json.RawMessage `json:"note"`
	}
	if json.Unmarshal(d, &env) != nil || env.Type != "aistats" {
		t.Fatal("bad envelope")
	}
	for _, k := range []string{`"hours":`, `"models":`, `"weekTokens":`, `"firstDay":"2026-12-15"`} {
		if !strings.Contains(string(env.Note), k) {
			t.Errorf("missing %s", k)
		}
	}
	if strings.Contains(string(d), "null") {
		t.Error("the phone can't read null lists")
	}
}

func TestLongTurnCountsInFullAndToolResultsAreSteps(t *testing.T) {
	lines := []string{
		`{"type":"user","timestamp":"2026-12-15T09:00:00Z","message":{"content":"build it"}}`,
		`{"type":"assistant","timestamp":"2026-12-15T09:01:00Z","message":{"id":"m1","content":[{"type":"tool_use"}],"usage":{"input_tokens":10,"output_tokens":5}}}`,
		`{"type":"user","timestamp":"2026-12-15T09:13:00Z","message":{"content":[{"type":"tool_result","content":"ok"}]}}`,
		`{"type":"assistant","timestamp":"2026-12-15T09:14:00Z","message":{"id":"m2","content":[{"type":"text","text":"Built."}],"usage":{"input_tokens":10,"output_tokens":5}}}`,
	}
	var last string
	evs := ClaudeCodeEvents(lines, "s", &last)
	// Then two more hours of work, a step every 10 minutes, and a reply after a 3-hour pause (not work).
	base, _ := time.Parse(time.RFC3339, "2026-12-15T09:14:00Z")
	for i := 1; i <= 12; i++ {
		evs = append(evs, Event{Source: ClaudeCode, At: base.Add(time.Duration(i) * 10 * time.Minute), Session: "s", Kind: Reply})
	}
	evs = append(evs, Event{Source: ClaudeCode, At: base.Add(5 * time.Hour), Session: "s", Kind: Reply})
	b := NewBook()
	b.Add(evs, time.UTC)
	d := b.DayTotal("2026-12-15")
	if d.WorkingSeconds != (14*60 + 7200) {
		t.Fatalf("working %v, want %v", d.WorkingSeconds, 14*60+7200)
	}
	if d.Replies != 1 || d.Prompts != 1 {
		t.Fatalf("replies %d prompts %d", d.Replies, d.Prompts)
	}
}

func TestGeminiCLIAndLMStudio(t *testing.T) {
	g := []byte(`{"sessionId":"g1","messages":[
		{"type":"user","timestamp":"2026-12-20T10:00:00Z","content":"fix the build please"},
		{"type":"gemini","timestamp":"2026-12-20T10:00:30Z","content":"Done.","model":"gemini-3-pro","tokens":{"input":1200,"output":80,"cached":200,"thoughts":20,"tool":5}}]}`)
	evs, n := GeminiCLIEvents(g, "x", 0)
	if n != 2 || len(evs) != 2 || evs[1].Input != 1005 || evs[1].Output != 100 || evs[1].Cached != 200 || evs[0].Words != 4 {
		t.Fatalf("gemini: %d %+v", n, evs)
	}
	if evs, _ := GeminiCLIEvents(g, "x", 2); len(evs) != 0 {
		t.Fatalf("gemini skip: %+v", evs)
	}
	l := []byte(`{"createdAt":1797000000000,"messages":[{"versions":[{"steps":[{"genInfo":{"stats":{"promptTokensCount":300,"predictedTokensCount":90}},"modelIdentifier":"qwen"}]}]}]}`)
	le, ln := LMStudioEvents(l, "c1", 0, time.Unix(0, 0))
	if ln != 1 || len(le) != 2 || le[1].Input != 300 || le[1].Output != 90 || le[1].Source != Ollama || le[1].At.Unix() != 1797000000 {
		t.Fatalf("lmstudio: %d %+v", ln, le)
	}
}

func TestPhoneMadeLinkPairs(t *testing.T) {
	p, ok := ParsePairing("gremlets://widget?room=abcdefgh2345&main=1#k=abcdefghijklmnopqrstu")
	if !ok || p.Room != "abcdefgh2345" || p.Secret != "abcdefghijklmnopqrstu" {
		t.Fatalf("%v %+v", ok, p)
	}
}
