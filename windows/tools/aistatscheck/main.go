// aistatscheck scans a home folder's AI logs with the Windows app's counter and prints the totals, for comparing
// with the Mac's counter on the same logs. With -seal it also writes a note sealed with a test pairing.
package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"net/http"
	"os"
	"time"

	"gremlets/internal/aistats"
)

func main() {
	home := flag.String("home", "", "home folder to scan")
	sealTo := flag.String("seal", "", "write a sealed note here")
	code := flag.String("code", "", "pairing code for -seal")
	post := flag.Bool("post", false, "also post the sealed note to the code's ntfy topic")
	flag.Parse()
	loc := time.Local
	s := aistats.NewScanner(aistats.DefaultPaths(*home, ""), "", loc)
	t0 := time.Now()
	s.Scan(time.Now())
	took := time.Since(t0)
	b := s.State.Book
	out := map[string]any{"days": len(b.Days), "sources": b.Sources(), "seconds": took.Seconds()}
	for _, src := range b.Sources() {
		d := b.Total(src)
		out[string(src)] = map[string]any{"prompts": d.Prompts, "wordsWritten": d.WordsWritten, "wordsBack": d.WordsBack,
			"replies": d.Replies, "input": d.InputTokens, "output": d.OutputTokens, "cached": d.CachedTokens,
			"sessions": d.Sessions, "active": int(d.ActiveSeconds), "working": int(d.WorkingSeconds), "models": d.Models}
	}
	j, _ := json.MarshalIndent(out, "", " ")
	fmt.Println(string(j))
	if *sealTo != "" {
		p, ok := aistats.ParsePairing(*code)
		if !ok {
			fmt.Fprintln(os.Stderr, "bad code")
			os.Exit(1)
		}
		bp := 80
		ch := true
		n := aistats.MakeNote(b, aistats.Computer{ID: "pc-test", Name: "Test PC", Model: "Windows · Test", Thermal: 1, CPU: 0.42, Memory: 0.61,
			BatteryPercent: &bp, Charging: &ch, UptimeHours: 5.5, At: float64(time.Now().Unix())}, time.Now())
		env, err := p.SealNote(n)
		if err != nil {
			panic(err)
		}
		os.WriteFile(*sealTo, []byte(env), 0o644)
		fmt.Fprintf(os.Stderr, "sealed %d bytes\n", len(env))
		if *post {
			if err := p.Post(&http.Client{Timeout: 20 * time.Second}, env); err != nil {
				fmt.Fprintln(os.Stderr, "post:", err)
				os.Exit(1)
			}
			fmt.Fprintln(os.Stderr, "posted to", aistats.Relay+"/"+p.Topic())
		}
	}
}
