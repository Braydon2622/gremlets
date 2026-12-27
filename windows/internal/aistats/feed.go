package aistats

import (
	"log"
	"net/http"
	"strconv"
	"sync"
	"time"
)

// Feed scans the logs every couple of minutes and sends the counts to the paired phone through ntfy.sh, within the
// same limits the Mac keeps: after a change at most every 20 minutes, and a heartbeat every 30.
type Feed struct {
	Scanner *Scanner
	// Pairing returns the current pairing (nil when the phone isn't connected).
	Pairing func() *Pairing
	// Computer returns how this PC is doing (filled in with today's AI figures by the feed).
	Computer func() Computer

	ScanEvery, MinGap, Heartbeat time.Duration

	mu      sync.Mutex
	today   Day
	life    Day
	streak  int
	sentAt  time.Time
	sentKey string
	lastErr error
	scanned bool
	client  *http.Client
	kick    chan bool // true: send now
}

// NewFeed sets up the usual timings.
func NewFeed(s *Scanner, pairing func() *Pairing, computer func() Computer) *Feed {
	return &Feed{Scanner: s, Pairing: pairing, Computer: computer, ScanEvery: 2 * time.Minute,
		MinGap: 20 * time.Minute, Heartbeat: 30 * time.Minute,
		client: &http.Client{Timeout: 20 * time.Second}, kick: make(chan bool, 1)}
}

// Run scans and sends until stop closes.
func (f *Feed) Run(stop <-chan struct{}) {
	t := time.NewTicker(f.ScanEvery)
	defer t.Stop()
	force := false
	for {
		f.step(time.Now(), force)
		select {
		case <-stop:
			return
		case <-t.C:
			force = false
		case force = <-f.kick:
		}
	}
}

// SendNow asks for a scan and a send right away (a new pairing, or the menu item).
func (f *Feed) SendNow() {
	select {
	case f.kick <- true:
	default:
	}
}

// Forget clears what was sent, so the next step sends at once.
func (f *Feed) Forget() {
	f.mu.Lock()
	f.sentAt, f.sentKey = time.Time{}, ""
	f.mu.Unlock()
}

func (f *Feed) step(now time.Time, force bool) {
	f.Scanner.Scan(now)
	b := f.Scanner.State.Book
	today := b.DayTotal(DayKey(now))
	life := b.Total("")
	f.mu.Lock()
	f.today, f.life, f.streak, f.scanned = today, life, b.Streak(now), true
	sentAt, sentKey := f.sentAt, f.sentKey
	f.mu.Unlock()

	p := f.Pairing()
	if p == nil {
		return
	}
	key := DayKey(now) + "|" + strconv.Itoa(life.Tokens()) + "|" + strconv.Itoa(life.Prompts) + "|" + strconv.Itoa(int(life.ActiveSeconds))
	gap := now.Sub(sentAt)
	if !(force || gap >= f.Heartbeat || (key != sentKey && gap >= f.MinGap)) {
		return
	}
	c := f.Computer()
	c.AITokensToday = today.Tokens()
	c.AIWorkingMinutesToday = int(today.WorkingSeconds / 60)
	c.At = float64(now.UnixNano()) / 1e9
	sealedNote, err := p.SealNote(MakeNote(b, c, now))
	if err == nil {
		err = p.Post(f.client, sealedNote)
	}
	f.mu.Lock()
	f.lastErr = err
	if err == nil {
		f.sentAt, f.sentKey = now, key
	}
	f.mu.Unlock()
	if err != nil {
		log.Printf("ai stats: %v", err)
	} else {
		log.Printf("ai stats sent (%d bytes)", len(sealedNote))
	}
}

// Status is what the tray menu shows.
type Status struct {
	Scanned     bool
	Today, Life Day
	Streak      int
	SentAt      time.Time
	LastErr     error
}

// Status reads the latest figures.
func (f *Feed) Status() Status {
	f.mu.Lock()
	defer f.mu.Unlock()
	return Status{Scanned: f.scanned, Today: f.today, Life: f.life, Streak: f.streak, SentAt: f.sentAt, LastErr: f.lastErr}
}

// FlexNumber writes big numbers the way people brag about them: 1.2M, 34K, 812.
func FlexNumber(n int) string {
	v := float64(n)
	a := v
	if a < 0 {
		a = -a
	}
	switch {
	case a >= 1e9:
		if v >= 1e10 {
			return strconv.FormatFloat(v/1e9, 'f', 0, 64) + "B"
		}
		return strconv.FormatFloat(v/1e9, 'f', 1, 64) + "B"
	case a >= 1e6:
		if v >= 1e7 {
			return strconv.FormatFloat(v/1e6, 'f', 0, 64) + "M"
		}
		return strconv.FormatFloat(v/1e6, 'f', 1, 64) + "M"
	case a >= 1e4:
		return strconv.FormatFloat(v/1e3, 'f', 0, 64) + "K"
	case a >= 1e3:
		return strconv.FormatFloat(v/1e3, 'f', 1, 64) + "K"
	}
	return strconv.Itoa(n)
}

// FlexDuration: "3 h 12 min", "45 min", "under a minute".
func FlexDuration(seconds float64) string {
	m := int(seconds / 60)
	switch {
	case m < 1:
		return "under a minute"
	case m < 60:
		return strconv.Itoa(m) + " min"
	case m%60 == 0:
		return strconv.Itoa(m/60) + " h"
	}
	return strconv.Itoa(m/60) + " h " + strconv.Itoa(m%60) + " min"
}
