package aistats

import (
	"encoding/json"
	"sort"
	"strconv"
	"strings"
	"time"
)

// Readers turn each tool's own logs into Events (ports of AIUsageReaders.swift).

func parseTime(raw json.RawMessage) (time.Time, bool) {
	var s string
	if json.Unmarshal(raw, &s) == nil {
		if t, err := time.Parse(time.RFC3339Nano, s); err == nil {
			return t, true
		}
		return time.Time{}, false
	}
	var f float64
	if json.Unmarshal(raw, &f) == nil {
		sec := int64(f)
		return time.Unix(sec, int64((f-float64(sec))*1e9)), true
	}
	return time.Time{}, false
}

// Words counts whitespace-separated words.
func Words(s string) int { return len(strings.Fields(s)) }

type part struct {
	Type string `json:"type"`
	Text string `json:"text"`
}

func partsText(ps []part) string {
	var b []string
	for _, p := range ps {
		if p.Type == "text" {
			b = append(b, p.Text)
		}
	}
	return strings.Join(b, " ")
}

type ccLine struct {
	Type        string          `json:"type"`
	Timestamp   json.RawMessage `json:"timestamp"`
	IsMeta      bool            `json:"isMeta"`
	IsSidechain bool            `json:"isSidechain"`
	TurnOrigin  *string         `json:"turnOrigin"`
	Message     *struct {
		Content json.RawMessage `json:"content"`
		Model   *string         `json:"model"`
		ID      *string         `json:"id"`
		Usage   map[string]any  `json:"usage"`
	} `json:"message"`
}

func num(v any) int {
	if f, ok := v.(float64); ok {
		return int(f)
	}
	return 0
}

// ClaudeCode reads Claude Code's session log (~/.claude/projects/<project>/<session>.jsonl). Assistant messages are
// split over several lines that repeat one message id and its usage: tokens count once per id (lastID carries the
// last id across reads of the same file).
func ClaudeCodeEvents(lines []string, session string, lastID *string) []Event {
	var out []Event
	for _, line := range lines {
		if !strings.Contains(line, `"type":"user"`) && !strings.Contains(line, `"type":"assistant"`) {
			continue
		}
		var l ccLine
		if json.Unmarshal([]byte(line), &l) != nil || l.Type == "" || l.Message == nil {
			continue
		}
		at, ok := parseTime(l.Timestamp)
		if !ok {
			continue
		}
		msg := l.Message
		if l.Type == "user" {
			if l.IsMeta || l.IsSidechain {
				continue
			}
			if l.TurnOrigin != nil && *l.TurnOrigin != "human" {
				continue
			}
			var text string
			var s string
			var parts []json.RawMessage
			if json.Unmarshal(msg.Content, &s) == nil {
				text = s
			} else if json.Unmarshal(msg.Content, &parts) == nil {
				var ps []part
				tool := false
				for _, raw := range parts {
					var p part
					if json.Unmarshal(raw, &p) != nil {
						continue
					}
					if p.Type == "tool_result" {
						tool = true
					}
					ps = append(ps, p)
				}
				if tool {
					// A tool finished: Claude is still mid-turn. A step for working time, nothing else.
					out = append(out, Event{Source: ClaudeCode, At: at, Session: session, Kind: Reply})
					continue
				}
				text = partsText(ps)
			}
			t := strings.TrimSpace(text)
			if t == "" || strings.HasPrefix(t, "<") || strings.HasPrefix(t, "Caveat:") {
				continue
			}
			out = append(out, Event{Source: ClaudeCode, At: at, Session: session, Kind: Prompt, Words: Words(t)})
			continue
		}
		model := ""
		if msg.Model != nil {
			model = *msg.Model
		}
		if model == "<synthetic>" {
			continue
		}
		var i, o, c int
		same := msg.ID != nil && lastID != nil && *lastID != "" && *msg.ID == *lastID
		if !same && msg.Usage != nil {
			i = num(msg.Usage["input_tokens"]) + num(msg.Usage["cache_creation_input_tokens"])
			o = num(msg.Usage["output_tokens"])
			c = num(msg.Usage["cache_read_input_tokens"])
		}
		if msg.ID != nil {
			*lastID = *msg.ID
		} else {
			*lastID = ""
		}
		var ps []part
		_ = json.Unmarshal(msg.Content, &ps)
		out = append(out, Event{Source: ClaudeCode, At: at, Session: session, Kind: Reply,
			Input: i, Output: o, Cached: c, Words: Words(partsText(ps)), Model: model})
	}
	return out
}

type codexLine struct {
	Timestamp json.RawMessage `json:"timestamp"`
	Type      string          `json:"type"`
	Payload   *struct {
		Type    string          `json:"type"`
		Model   *string         `json:"model"`
		Message json.RawMessage `json:"message"`
		Info    *struct {
			Last map[string]any `json:"last_token_usage"`
		} `json:"info"`
	} `json:"payload"`
}

// CodexEvents reads a Codex session log (~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl). model carries the model
// across reads (it's announced once per turn in turn_context).
func CodexEvents(lines []string, session string, model *string) []Event {
	var out []Event
	for _, line := range lines {
		var l codexLine
		if json.Unmarshal([]byte(line), &l) != nil || l.Payload == nil {
			continue
		}
		at, ok := parseTime(l.Timestamp)
		if !ok {
			continue
		}
		p := l.Payload
		if l.Type == "turn_context" && p.Model != nil {
			*model = *p.Model
			continue
		}
		if l.Type != "event_msg" {
			continue
		}
		var text string
		_ = json.Unmarshal(p.Message, &text)
		switch p.Type {
		case "user_message":
			if t := strings.TrimSpace(text); t != "" {
				out = append(out, Event{Source: Codex, At: at, Session: session, Kind: Prompt, Words: Words(t)})
			}
		case "agent_message":
			out = append(out, Event{Source: Codex, At: at, Session: session, Kind: Reply, Words: Words(text), Model: *model})
		case "exec_command_end", "patch_apply_end", "mcp_tool_call_end":
			// A tool finished mid-turn: a step for working time only.
			out = append(out, Event{Source: Codex, At: at, Session: session, Kind: Reply, Model: *model})
		case "token_count":
			if p.Info == nil || p.Info.Last == nil {
				continue
			}
			u := p.Info.Last
			cached := num(u["cached_input_tokens"])
			input := num(u["input_tokens"]) - cached
			if input < 0 {
				input = 0
			}
			output := num(u["output_tokens"]) + num(u["reasoning_output_tokens"])
			out = append(out, Event{Source: Codex, At: at, Session: session, Kind: Reply, Input: input, Output: output, Cached: cached, Model: *model})
		}
	}
	return out
}

var ollamaRoutes = []string{"/api/chat", "/api/generate", "/v1/chat/completions", "/v1/completions"}

// OllamaEvents reads Ollama's server log, where every request is a GIN line:
// `[GIN] 2026/12/15 - 10:22:33 | 200 |  2.345678s |  127.0.0.1 | POST  "/api/chat"`.
// Each chat or generate request counts as one prompt plus its time as compute.
func OllamaEvents(lines []string, loc *time.Location) []Event {
	var out []Event
	for _, line := range lines {
		if !strings.HasPrefix(line, "[GIN]") {
			continue
		}
		raw := strings.Split(line, "|")
		if len(raw) < 5 {
			continue
		}
		f := make([]string, len(raw))
		for i, s := range raw {
			f[i] = strings.TrimSpace(s)
		}
		if f[1] != "200" {
			continue
		}
		hit := false
		for _, r := range ollamaRoutes {
			if strings.Contains(f[4], r) {
				hit = true
			}
		}
		if !hit {
			continue
		}
		stamp := strings.TrimSpace(strings.Replace(f[0], "[GIN]", "", 1))
		at, err := time.ParseInLocation("2006/01/02 - 15:04:05", stamp, loc)
		if err != nil {
			continue
		}
		d, _ := time.ParseDuration(f[2])
		out = append(out,
			Event{Source: Ollama, At: at, Session: "ollama", Kind: Prompt},
			Event{Source: Ollama, At: at, Session: "ollama", Kind: Compute, Seconds: d.Seconds()})
	}
	return out
}

// looseDate reads the many ways chat files write a time: ISO text, seconds or milliseconds, {"$date": …}.
func looseDate(v any) (time.Time, bool) {
	switch x := v.(type) {
	case map[string]any:
		if d, ok := x["$date"]; ok {
			return looseDate(d)
		}
		return looseDate(x["$numberLong"])
	case string:
		if t, err := time.Parse(time.RFC3339Nano, x); err == nil {
			return t, true
		}
		if f, err := strconv.ParseFloat(x, 64); err == nil {
			return looseDate(f)
		}
	case float64:
		if x > 100_000_000_000 {
			x /= 1000
		}
		sec := int64(x)
		return time.Unix(sec, int64((x-float64(sec))*1e9)), true
	}
	return time.Time{}, false
}

// GeminiCLIEvents reads a Gemini CLI chat (~/.gemini/tmp/<project>/chats/session-*.json), rewritten whole as the chat
// goes on: events for the messages after the first skip, and how many messages there are.
func GeminiCLIEvents(data []byte, fallback string, skip int) ([]Event, int) {
	var root struct {
		SessionID string           `json:"sessionId"`
		Messages  []map[string]any `json:"messages"`
	}
	if json.Unmarshal(data, &root) != nil || root.Messages == nil {
		return nil, skip
	}
	session := root.SessionID
	if session == "" {
		session = fallback
	}
	var out []Event
	for i, m := range root.Messages {
		if i < skip {
			continue
		}
		at, ok := looseDate(m["timestamp"])
		if !ok {
			continue
		}
		text, _ := m["content"].(string)
		if text == "" {
			if parts, ok := m["content"].([]any); ok {
				var b []string
				for _, p := range parts {
					if pm, ok := p.(map[string]any); ok {
						if t, ok := pm["text"].(string); ok {
							b = append(b, t)
						}
					}
				}
				text = strings.Join(b, " ")
			}
		}
		typ, _ := m["type"].(string)
		switch strings.ToLower(typ) {
		case "user":
			t := strings.TrimSpace(text)
			if t == "" || strings.HasPrefix(t, "/") {
				continue
			}
			out = append(out, Event{Source: GeminiCLI, At: at, Session: session, Kind: Prompt, Words: Words(t)})
		case "gemini", "model", "assistant":
			tk, _ := m["tokens"].(map[string]any)
			cached := num(tk["cached"])
			input := num(tk["input"]) - cached
			if input < 0 {
				input = 0
			}
			model, _ := m["model"].(string)
			out = append(out, Event{Source: GeminiCLI, At: at, Session: session, Kind: Reply, Words: Words(text),
				Input: input + num(tk["tool"]), Output: num(tk["output"]) + num(tk["thoughts"]), Cached: cached, Model: model})
		}
	}
	return out, len(root.Messages)
}

// LMStudioEvents reads an LM Studio conversation (~/.lmstudio/conversations/*.conversation.json). Its replies carry
// generation stats somewhere inside (the shape has moved between versions): every object with prompt / predicted
// token counts is one reply, counted with local models.
func LMStudioEvents(data []byte, session string, skip int, fallback time.Time) ([]Event, int) {
	var root any
	if json.Unmarshal(data, &root) != nil {
		return nil, skip
	}
	base := fallback
	if m, ok := root.(map[string]any); ok {
		if t, ok := looseDate(m["createdAt"]); ok {
			base = t
		}
	}
	var stats []map[string]any
	var walk func(any)
	walk = func(x any) {
		switch v := x.(type) {
		case map[string]any:
			_, a := v["predictedTokensCount"]
			_, b := v["completion_tokens"]
			_, c := v["promptTokensCount"]
			if a || b || c {
				stats = append(stats, v)
			}
			keys := make([]string, 0, len(v))
			for k := range v {
				keys = append(keys, k)
			}
			sort.Strings(keys)
			for _, k := range keys {
				walk(v[k])
			}
		case []any:
			for _, e := range v {
				walk(e)
			}
		}
	}
	walk(root)
	var out []Event
	for i, st := range stats {
		if i < skip {
			continue
		}
		at := fallback
		if i == 0 {
			at = base
		}
		if t, ok := looseDate(st["createdAt"]); ok {
			at = t
		} else if t, ok := looseDate(st["timestamp"]); ok {
			at = t
		}
		in, out2 := num(st["promptTokensCount"]), num(st["predictedTokensCount"])
		if in == 0 {
			in = num(st["prompt_tokens"])
		}
		if out2 == 0 {
			out2 = num(st["completion_tokens"])
		}
		model, _ := st["modelIdentifier"].(string)
		out = append(out, Event{Source: Ollama, At: at, Session: "lmstudio-" + session, Kind: Prompt},
			Event{Source: Ollama, At: at, Session: "lmstudio-" + session, Kind: Reply, Input: in, Output: out2, Model: model})
	}
	return out, len(stats)
}
