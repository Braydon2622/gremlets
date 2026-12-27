// Package assets embeds the species sprite sheets (synced from ../Species by tools/syncassets).
package assets

import (
	"embed"
	"io/fs"
)

//go:embed species
var files embed.FS

// Species is the embedded species/ tree: species/<id>/{sheet.png,sheet.json,species.json}.
func Species() fs.FS {
	sub, err := fs.Sub(files, "species")
	if err != nil {
		panic(err)
	}
	return sub
}
