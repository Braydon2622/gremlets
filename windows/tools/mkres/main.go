// Command mkres makes the Windows resources for cmd/gremlets: the app icon (a Gremlet's idle frame, pixel-scaled),
// the manifest (per-monitor DPI aware v2, asInvoker) and version info, as .syso files the Go linker picks up.
//
//	go run ./tools/mkres -version 1.0.0 -out cmd/gremlets -ico dist/Gremlets.ico
package main

import (
	"flag"
	"fmt"
	"image"
	"os"
	"path/filepath"

	"github.com/tc-hib/winres"
	"github.com/tc-hib/winres/version"

	"gremlets/assets"
	"gremlets/internal/render"
	"gremlets/internal/sprite"
)

func main() {
	ver := flag.String("version", "1.0.0", "app version")
	out := flag.String("out", "cmd/gremlets", "folder for the .syso files")
	ico := flag.String("ico", "", "also write the icon here (.ico)")
	species := flag.String("species", "mossfawn", "whose idle frame becomes the icon")
	flag.Parse()
	if err := run(*ver, *out, *ico, *species); err != nil {
		fmt.Fprintln(os.Stderr, "mkres:", err)
		os.Exit(1)
	}
}

func run(ver, out, icoPath, id string) error {
	sp, err := sprite.LoadSpecies(assets.Species(), id)
	if err != nil {
		return err
	}
	frame := sp.Sheet.Frames[sp.Sheet.Tags["idle"].From]
	var imgs []image.Image
	for _, s := range []int{16, 20, 24, 32, 40, 48, 64, 128, 256} {
		imgs = append(imgs, render.Icon(frame, s))
	}
	icon, err := winres.NewIconFromImages(imgs)
	if err != nil {
		return err
	}
	rs := &winres.ResourceSet{}
	if err := rs.SetIcon(winres.Name("APP"), icon); err != nil {
		return err
	}
	rs.SetManifest(winres.AppManifest{
		Description:    "Gremlets",
		Compatibility:  winres.Win10AndAbove,
		ExecutionLevel: winres.AsInvoker,
		DPIAwareness:   winres.DPIPerMonitorV2,
		LongPathAware:  true,
	})
	vi := version.Info{}
	vi.SetFileVersion(ver)
	vi.SetProductVersion(ver)
	for k, v := range map[string]string{
		version.ProductName: "Gremlets", version.FileDescription: "Gremlets: little pixel creatures on your desktop",
		version.OriginalFilename: "Gremlets.exe", version.InternalName: "Gremlets",
	} {
		if err := vi.Set(0x0409, k, v); err != nil {
			return err
		}
	}
	rs.SetVersionInfo(vi)
	for _, arch := range []winres.Arch{winres.ArchAMD64, winres.ArchARM64} {
		f, err := os.Create(filepath.Join(out, fmt.Sprintf("rsrc_windows_%s.syso", arch)))
		if err != nil {
			return err
		}
		if err := rs.WriteObject(f, arch); err != nil {
			f.Close()
			return err
		}
		if err := f.Close(); err != nil {
			return err
		}
	}
	if icoPath != "" {
		if err := os.MkdirAll(filepath.Dir(icoPath), 0o755); err != nil {
			return err
		}
		f, err := os.Create(icoPath)
		if err != nil {
			return err
		}
		defer f.Close()
		return icon.SaveICO(f)
	}
	return nil
}
