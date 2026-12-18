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

func TestAHandedOutSpareKeepsItsSessionUnderItsNewName(t *testing.T) {
	scope := t.TempDir()
	if err := ArmAndroid(".spare", scope, "/", "/android/slot-3"); err != nil {
		t.Fatal(err)
	}
	mutex.Lock()
	sessions["s9"] = &Session{ID: "s9", Name: ".spare", Android: ".spare", scope: scope}
	mutex.Unlock()
	t.Cleanup(func() {
		mutex.Lock()
		delete(sessions, "s9")
		delete(armed, scope)
		mutex.Unlock()
	})

	RenameAndroid(".spare", "work")

	if session, ok := AndroidSession("work"); !ok || session.ID != "s9" || session.Name != "work" {
		t.Errorf("work's session %+v, %v; want the spare's s9 under the name work", session, ok)
	}
	if _, ok := AndroidSession(".spare"); ok {
		t.Error("the spare's name still has a session")
	}
	if err := ArmAndroid("work", scope, "/", "/android/slot-3"); err != nil {
		t.Fatal(err)
	}
	if template := armed[scope]; template.Android != "work" {
		t.Errorf("the instance's next boot starts a session for %q, want work", template.Android)
	}
}
