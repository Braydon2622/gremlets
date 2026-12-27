//go:build !windows

// Command gremlets is the Windows app. On other systems it only explains how to see it: run cmd/preview.
package main

import (
	"fmt"
	"os"
)

func main() {
	fmt.Fprintln(os.Stderr, "Gremlets for Windows only runs on Windows. Try: go run ./cmd/preview")
	os.Exit(1)
}
