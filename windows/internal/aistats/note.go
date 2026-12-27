package aistats

import (
	"bytes"
	"crypto/aes"
	"crypto/cipher"
	"crypto/hkdf"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"net/http"
	"net/url"
	"sort"
	"strings"
	"time"
	"unicode"
)

// Computer is how this PC is doing, for the phone's Computers screen (the phone's ComputerStat).
type Computer struct {
	ID    string `json:"id"`
	Name  string `json:"name"`
	Model string `json:"model"` // contains "Windows", so the phone draws a PC
	// Thermal: 0 cool … 3 too hot. Windows gives no temperature without admin rights, so it's judged from CPU load.
	Thermal               int      `json:"thermal"`
	BatteryC              *float64 `json:"batteryC,omitempty"`
	CPU                   float64  `json:"cpu"`
	Memory                float64  `json:"memory"`
	BatteryPercent        *int     `json:"batteryPercent,omitempty"`
	Charging              *bool    `json:"charging,omitempty"`
	UptimeHours           float64  `json:"uptimeHours"`
	AITokensToday         int      `json:"aiTokensToday"`
	AIWorkingMinutesToday int      `json:"aiWorkingMinutesToday"`
	At                    float64  `json:"at"` // seconds since 1970
}

// Tool is one tool's today and lifetime in a note.
type Tool struct {
	Source   Source `json:"source"`
	Today    Day    `json:"today"`
	Lifetime Day    `json:"lifetime"`
}

// Note is what a computer sends the phone (the phone's AIStatsNote).
type Note struct {
	Computer           Computer `json:"computer"`
	Tools              []Tool   `json:"tools"`
	WeekTokens         []int    `json:"weekTokens"`
	WeekWorkingMinutes []int    `json:"weekWorkingMinutes"`
	Streak             int      `json:"streak"`
	ActiveDays         int      `json:"activeDays"`
	FirstDay           *string  `json:"firstDay,omitempty"`
	Day                string   `json:"day"`
}

// Today is every tool today.
func (n Note) Today() Day {
	out := NewDay()
	for _, t := range n.Tools {
		out = out.Plus(t.Today)
	}
	return out
}

func slim(d Day, keepHours bool) Day {
	type kv struct {
		k string
		v int
	}
	var all []kv
	for k, v := range d.Models {
		all = append(all, kv{k, v})
	}
	sort.Slice(all, func(i, j int) bool { return all[i].v > all[j].v || (all[i].v == all[j].v && all[i].k < all[j].k) })
	d.Models = map[string]int{}
	for i, m := range all {
		if i == 3 {
			break
		}
		d.Models[m.k] = m.v
	}
	if !keepHours {
		d.Hours = []float64{}
		return d
	}
	h := make([]float64, len(d.Hours))
	for i, s := range d.Hours {
		h[i] = math.Round(s/60) * 60
	}
	d.Hours = h
	return d
}

// MakeNote builds the note from a book, as of now (in now's location).
func MakeNote(b *Book, c Computer, now time.Time) Note {
	today := DayKey(now)
	n := Note{Computer: c, Tools: []Tool{}, Day: today, Streak: b.Streak(now), ActiveDays: len(b.Days)}
	for _, s := range b.Sources() {
		td := NewDay()
		if d := b.Days[today][s]; d != nil {
			td = *d
		}
		n.Tools = append(n.Tools, Tool{Source: s, Today: slim(td, true), Lifetime: slim(b.Total(s), false)})
	}
	for back := 6; back >= 0; back-- {
		d := b.DayTotal(DayKey(now.AddDate(0, 0, -back)))
		n.WeekTokens = append(n.WeekTokens, d.Tokens())
		n.WeekWorkingMinutes = append(n.WeekWorkingMinutes, int(d.WorkingSeconds/60))
	}
	for k := range b.Days {
		if n.FirstDay == nil || k < *n.FirstDay {
			k := k
			n.FirstDay = &k
		}
	}
	return n
}

// MaxRelayBytes: ntfy takes 4096 bytes a message; sealing turns 2800 bytes into about 3800.
const MaxRelayBytes = 2800

type envelope struct {
	Note Note   `json:"note"`
	Type string `json:"type"`
}

// RelayData is the note's JSON for the relay, trimmed under maxBytes: today's hours first, then the model lists,
// then the quietest tools.
func (n Note) RelayData(maxBytes int) ([]byte, error) {
	n.Tools = append([]Tool(nil), n.Tools...)
	size := func() ([]byte, error) { return json.Marshal(envelope{Note: n, Type: "aistats"}) }
	d, err := size()
	if err != nil || len(d) <= maxBytes {
		return d, err
	}
	for i := range n.Tools {
		n.Tools[i].Today.Hours = []float64{}
	}
	if d, err = size(); err != nil || len(d) <= maxBytes {
		return d, err
	}
	for i := range n.Tools {
		n.Tools[i].Today.Models = map[string]int{}
		top := ""
		for k, v := range n.Tools[i].Lifetime.Models {
			if top == "" || v > n.Tools[i].Lifetime.Models[top] {
				top = k
			}
		}
		m := map[string]int{}
		if top != "" {
			m[top] = n.Tools[i].Lifetime.Models[top]
		}
		n.Tools[i].Lifetime.Models = m
	}
	if d, err = size(); err != nil || len(d) <= maxBytes {
		return d, err
	}
	sort.SliceStable(n.Tools, func(i, j int) bool {
		a, b := n.Tools[i], n.Tools[j]
		return a.Lifetime.Tokens()+a.Today.Tokens() > b.Lifetime.Tokens()+b.Today.Tokens()
	})
	for len(n.Tools) > 1 {
		n.Tools = n.Tools[:len(n.Tools)-1]
		if d, err = size(); err != nil || len(d) <= maxBytes {
			return d, err
		}
	}
	return d, err
}

// --- Pairing and the seal (WidgetPairing and NoteSeal on the Mac and phone) ---

// Pairing is the iPhone link: the same room and secret the Mac shows as a QR code and a code.
type Pairing struct {
	Room   string `json:"room"`
	Secret string `json:"secret"`
}

// Relay is the public ntfy server the phone polls.
const Relay = "https://ntfy.sh"

// Topic is the ntfy topic for the pairing's room.
func (p Pairing) Topic() string { return "gremlets-widget-" + p.Room }

// ParsePairing reads a pasted "room-secret" code or a gremlets://widget?room=…#k=… link.
func ParsePairing(text string) (Pairing, bool) {
	t := strings.TrimSpace(text)
	clean := func(s string) string {
		return strings.Map(func(r rune) rune {
			if unicode.IsLetter(r) || unicode.IsDigit(r) {
				return r
			}
			return -1
		}, s)
	}
	var room, secret string
	if strings.HasPrefix(t, "gremlets://") {
		u, err := url.Parse(t)
		if err != nil {
			return Pairing{}, false
		}
		room = clean(u.Query().Get("room"))
		if strings.HasPrefix(u.Fragment, "k=") {
			secret = clean(u.Fragment[2:])
		}
	} else {
		// A code may arrive inside a sentence ("Gremlets code: abc-def"); take the last word with a dash.
		fields := strings.Fields(t)
		for i := len(fields) - 1; i >= 0; i-- {
			if strings.Contains(fields[i], "-") {
				t = fields[i]
				break
			}
		}
		parts := strings.SplitN(t, "-", 2)
		if len(parts) != 2 {
			return Pairing{}, false
		}
		room, secret = clean(parts[0]), clean(parts[1])
	}
	if len(room) < 8 || len(room) > 24 || len(secret) < 16 || len(secret) > 64 {
		return Pairing{}, false
	}
	return Pairing{Room: strings.ToLower(room), Secret: secret}, true
}

var salt = []byte("gremlets-terrarium-v1")

func (p Pairing) key() ([]byte, error) {
	return hkdf.Key(sha256.New, []byte(p.Secret), salt, p.Room, 32)
}

type sealed struct {
	C string `json:"c"`
	N string `json:"n"`
	V int    `json:"v"`
}

// Seal encrypts plaintext for the room: AES-GCM with the pairing key, the room bound in as additional data.
func (p Pairing) Seal(plain []byte) (string, error) {
	k, err := p.key()
	if err != nil {
		return "", err
	}
	block, err := aes.NewCipher(k)
	if err != nil {
		return "", err
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		return "", err
	}
	nonce := make([]byte, gcm.NonceSize())
	if _, err := rand.Read(nonce); err != nil {
		return "", err
	}
	box := gcm.Seal(nil, nonce, plain, []byte(p.Room))
	out, err := json.Marshal(sealed{C: base64.StdEncoding.EncodeToString(box), N: base64.StdEncoding.EncodeToString(nonce), V: 2})
	return string(out), err
}

// Open decrypts a sealed note (for tests and for reading the phone's own notes later).
func (p Pairing) Open(env string) ([]byte, error) {
	var s sealed
	if err := json.Unmarshal([]byte(env), &s); err != nil || s.V != 2 {
		return nil, errors.New("not a sealed note")
	}
	n, err1 := base64.StdEncoding.DecodeString(s.N)
	c, err2 := base64.StdEncoding.DecodeString(s.C)
	if err1 != nil || err2 != nil || len(n) != 12 || len(c) < 16 {
		return nil, errors.New("not a sealed note")
	}
	k, err := p.key()
	if err != nil {
		return nil, err
	}
	block, _ := aes.NewCipher(k)
	gcm, _ := cipher.NewGCM(block)
	return gcm.Open(nil, n, c, []byte(p.Room))
}

// SealNote trims, wraps and seals a note for the relay.
func (p Pairing) SealNote(n Note) (string, error) {
	d, err := n.RelayData(MaxRelayBytes)
	if err != nil {
		return "", err
	}
	return p.Seal(d)
}

// Post sends a sealed note to the room's ntfy topic, where the phone polls for it. It's kept in ntfy's cache, never
// pushed to anyone (X-Firebase: no).
func (p Pairing) Post(client *http.Client, sealedNote string) error {
	req, err := http.NewRequest("POST", Relay+"/"+p.Topic(), bytes.NewBufferString(sealedNote))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "text/plain")
	req.Header.Set("X-Firebase", "no")
	resp, err := client.Do(req)
	if err != nil {
		return err
	}
	resp.Body.Close()
	if resp.StatusCode != 200 {
		return fmt.Errorf("ntfy: %s", resp.Status)
	}
	return nil
}
