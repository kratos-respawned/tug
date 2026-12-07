package gui

import (
	"os"
	"path/filepath"
	"testing"
)

func TestDesktopNameFindsTheEntryThatRunsTheCommand(t *testing.T) {
	root := t.TempDir()
	folder := filepath.Join(root, "usr/share/applications")
	os.MkdirAll(folder, 0o755)
	files := map[string]string{
		"org.gtk.Demo4.desktop": "[Desktop Entry]\nName=GTK Demo\nExec=gtk4-demo\n\n[Desktop Action x]\nName=Other\nExec=other\n",
		"foot-server.desktop":   "[Desktop Entry]\nName=Foot Server\nExec=foot --server\n",
		"xterm-tiny.desktop":    "[Desktop Entry]\nName=Hidden\nExec=xterm\nNoDisplay=true\n",
		"foot.desktop":          "[Desktop Entry]\nName=Foot\nExec=/usr/bin/foot\n",
		"firefox-esr.desktop":   "[Desktop Entry]\nName=Firefox ESR\nExec=/usr/lib/firefox-esr/firefox-esr %u\n",
	}
	for file, text := range files {
		os.WriteFile(filepath.Join(folder, file), []byte(text), 0o644)
	}
	cases := []struct{ appID, command, want string }{
		{"", "/usr/bin/gtk4-demo", "GTK Demo"},
		{"", "foot", "Foot"},
		{"", "other", "other"},
		{"", "xterm", "xterm"},
		{"", "firefox-esr", "Firefox ESR"},
		{"org.gtk.Demo4", "", "GTK Demo"},
		{"unknown", "", ""},
	}
	for _, c := range cases {
		if got := desktopName(root, c.appID, c.command); got != c.want {
			t.Errorf("desktopName(%q, %q) = %q, want %q", c.appID, c.command, got, c.want)
		}
	}
}
