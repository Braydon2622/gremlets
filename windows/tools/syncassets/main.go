// Command syncassets copies the free Gremlets (every species whose family is not "versiontwo") from the
// repository's Species/ folder into windows/assets/species/, where go:embed can reach them.
//
//	go run ./tools/syncassets ../Species assets/species
package main

import (
	"encoding/json"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"sort"
)

func main() {
	if len(os.Args) != 3 {
		fmt.Fprintln(os.Stderr, "usage: syncassets <Species dir> <dest dir>")
		os.Exit(2)
	}
	src, dst := os.Args[1], os.Args[2]
	entries, err := os.ReadDir(src)
	if err != nil {
		fail(err)
	}
	if err := os.RemoveAll(dst); err != nil {
		fail(err)
	}
	var kept []string
	for _, e := range entries {
		if !e.IsDir() {
			continue
		}
		dir := filepath.Join(src, e.Name())
		raw, err := os.ReadFile(filepath.Join(dir, "species.json"))
		if err != nil {
			continue
		}
		var info struct{ Family string }
		if json.Unmarshal(raw, &info) != nil || info.Family == "versiontwo" {
			continue
		}
		if _, err := os.Stat(filepath.Join(dir, "sheet.png")); err != nil {
			continue
		}
		out := filepath.Join(dst, e.Name())
		if err := os.MkdirAll(out, 0o755); err != nil {
			fail(err)
		}
		for _, f := range []string{"sheet.png", "sheet.json", "species.json"} {
			if err := copyFile(filepath.Join(dir, f), filepath.Join(out, f)); err != nil {
				fail(err)
			}
		}
		kept = append(kept, e.Name())
	}
	sort.Strings(kept)
	fmt.Printf("synced %d species into %s\n", len(kept), dst)
}

func copyFile(a, b string) error {
	in, err := os.Open(a)
	if err != nil {
		return err
	}
	defer in.Close()
	out, err := os.Create(b)
	if err != nil {
		return err
	}
	if _, err := io.Copy(out, in); err != nil {
		out.Close()
		return err
	}
	return out.Close()
}

func fail(err error) {
	fmt.Fprintln(os.Stderr, "syncassets:", err)
	os.Exit(1)
}
