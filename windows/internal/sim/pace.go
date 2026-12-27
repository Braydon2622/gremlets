package sim

import (
	"path/filepath"
	"strings"
)

// Pace is what you seem to be up to, from which app is in front (never what's in it).
type Pace int

const (
	PaceNormal   Pace = iota
	PaceBusy          // code editors, terminals, office apps
	PaceMusic         // a music app in front
	PaceWatching      // a video player or streaming app
	PacePlay          // a game or a game launcher
	PaceAway          // no input for a while
)

func (p Pace) String() string {
	return [...]string{"normal", "busy", "music", "watching", "play", "away"}[p]
}

var paceApps = []struct {
	pace  Pace
	names []string
}{
	{PaceBusy, []string{"code", "code - insiders", "cursor", "windsurf", "zed", "devenv", "rider64", "idea64", "pycharm64", "webstorm64",
		"goland64", "clion64", "studio64", "sublime_text", "notepad++", "vim", "gvim", "nvim", "emacs", "windowsterminal", "wt",
		"cmd", "powershell", "pwsh", "conhost", "wezterm-gui", "alacritty", "mintty", "claude", "winword", "excel", "powerpnt",
		"onenote", "obsidian", "notion", "figma", "aseprite", "blender", "unity", "photoshop", "illustrator"}},
	{PaceMusic, []string{"spotify", "music.ui", "itunes", "applemusic", "tidal", "deezer", "foobar2000", "musicbee", "aimp", "winamp"}},
	{PaceWatching, []string{"vlc", "mpc-hc", "mpc-hc64", "mpc-be64", "potplayermini64", "potplayermini", "mpv", "netflix",
		"wmplayer", "video.ui", "microsoft.media.player", "plex", "plexamp", "stremio", "twitch", "disney+", "primevideo", "kodi"}},
	{PacePlay, []string{"steam", "steamwebhelper", "epicgameslauncher", "battle.net", "riotclientservices", "leagueclient",
		"minecraft", "javaw", "minecraftlauncher", "gog galaxy", "galaxyclient", "playnite.desktopapp", "xboxapp", "gamebar",
		"robloxplayerbeta", "eadesktop", "ubisoftconnect", "upc"}},
}

// ClassifyExe maps the front app's executable (a path or a bare name) and the seconds since the last key or click
// to a pace. Unknown apps are PaceNormal.
func ClassifyExe(exe string, idleSeconds float64) Pace {
	if idleSeconds > 300 {
		return PaceAway
	}
	name := strings.ToLower(filepath.Base(strings.ReplaceAll(exe, `\`, "/")))
	name = strings.TrimSuffix(name, ".exe")
	if name == "" {
		return PaceNormal
	}
	for _, g := range paceApps {
		for _, n := range g.names {
			if name == n {
				return g.pace
			}
		}
	}
	// Many games live under a Steam library folder.
	if p := strings.ToLower(strings.ReplaceAll(exe, `\`, "/")); strings.Contains(p, "/steamapps/common/") || strings.Contains(p, "/epic games/") {
		return PacePlay
	}
	return PaceNormal
}
