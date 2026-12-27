package render

import (
	"image"
	"image/color"
)

func rgb(v uint32) color.NRGBA {
	return color.NRGBA{uint8(v >> 16), uint8(v >> 8), uint8(v), 255}
}

var (
	iconHeart = fromRows([]string{
		".kk.kk.",
		"krRkrrk",
		"kRrrrrk",
		".krrrk.",
		"..krk..",
		"...k...",
	}, map[rune]color.NRGBA{'k': rgb(0x8A2A44), 'r': rgb(0xFF6B8B), 'R': rgb(0xFFC2D1)})

	iconZ = fromRows([]string{
		"zzzz",
		"..z.",
		".z..",
		"zzzz",
	}, map[rune]color.NRGBA{'z': rgb(0xE8F0FF)})

	iconNote = fromRows([]string{
		"..kkk",
		"..knk",
		"..k.k",
		"kkk.k",
		"knk..",
		"kkk..",
	}, map[rune]color.NRGBA{'k': rgb(0x3B2F6B), 'n': rgb(0xB98CFF)})

	iconDrop = fromRows([]string{
		".b.",
		"bBb",
		"bbb",
	}, map[rune]color.NRGBA{'b': rgb(0x4FA8F0), 'B': rgb(0xBFE6FF)})

	iconSpark = fromRows([]string{
		"..y..",
		".yWy.",
		"yWWWy",
		".yWy.",
		"..y..",
	}, map[rune]color.NRGBA{'y': rgb(0xFFD84A), 'W': rgb(0xFFF8D0)})

	iconStar = fromRows([]string{
		".y.",
		"yWy",
		".y.",
	}, map[rune]color.NRGBA{'y': rgb(0xFFD84A), 'W': rgb(0xFFFFFF)})

	iconClip = fromRows([]string{
		"g.",
		".G",
	}, map[rune]color.NRGBA{'g': rgb(0x5E9E46), 'G': rgb(0x8BD66A)})

	iconBang = fromRows([]string{
		"kkk",
		"kok",
		"kok",
		"kok",
		"kkk",
		"kok",
		"kkk",
	}, map[rune]color.NRGBA{'k': rgb(0x5A2A10), 'o': rgb(0xFFB02E)})

	// A tiny laptop for the Gremlet that works with Claude (two frames: the screen flickers as it types).
	propLaptop = [2]*image.NRGBA{
		fromRows([]string{
			"..kkkkkkk",
			"..ksSsssk",
			"..kssSssk",
			"..ksssSsk",
			"..kkkkkkk",
			"kkkkkkkkk",
			"kggggggkk",
		}, map[rune]color.NRGBA{'k': rgb(0x2E2A36), 's': rgb(0x9BE7C4), 'S': rgb(0xE9FFF4), 'g': rgb(0x8C8796)}),
		fromRows([]string{
			"..kkkkkkk",
			"..kssSssk",
			"..ksSsssk",
			"..ksssSSk",
			"..kkkkkkk",
			"kkkkkkkkk",
			"kggggggkk",
		}, map[rune]color.NRGBA{'k': rgb(0x2E2A36), 's': rgb(0x9BE7C4), 'S': rgb(0xE9FFF4), 'g': rgb(0x8C8796)}),
	}

	// A little watering can, spout to the right.
	propCan = fromRows([]string{
		"..kkk....",
		".k...k...",
		"kkkkkkk.k",
		"kbBbbbkkk",
		"kbbbbbkk.",
		"kbbbbbk..",
		"kkkkkkk..",
	}, map[rune]color.NRGBA{'k': rgb(0x1F4E6E), 'b': rgb(0x56A9D9), 'B': rgb(0xBFE6FF)})
)

func particleIcon(kind string) *image.NRGBA {
	switch kind {
	case "heart":
		return iconHeart
	case "z":
		return iconZ
	case "note":
		return iconNote
	case "drop":
		return iconDrop
	case "spark":
		return iconSpark
	case "star":
		return iconStar
	case "clip":
		return iconClip
	case "bang":
		return iconBang
	}
	return nil
}
