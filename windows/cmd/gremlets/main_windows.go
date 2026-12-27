// Command gremlets is the Windows app: little pixel creatures that live on your desktop.
package main

import (
	"log"

	"gremlets/internal/win"
)

func main() {
	if err := win.Run(); err != nil {
		log.Fatal(err)
	}
}
