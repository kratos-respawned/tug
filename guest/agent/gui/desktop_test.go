package gui

import (
	"os"
	"path/filepath"
	"reflect"
	"testing"
)

func TestScanAppsFindsWhatAMacLauncherNeeds(t *testing.T) {
	root := t.TempDir()
	outside := filepath.Join(t.TempDir(), "outside.desktop")
	write(t, outside, "[Desktop Entry]\nType=Application\nName=Escaped\nExec=escaped\n")
	files := map[string]string{
		"usr/share/applications/gimp.desktop": "# GIMP\n[Desktop Entry]\nType=Application\nName=GIMP\nName[de]=GIMP de\n" +
			"Exec=gimp-2.10 %U\nIcon=gimp\nStartupWMClass=gimp-2.10\n\n[Desktop Action new]\nName=New Window\nExec=gimp --new\n",
		"usr/share/applications/editor.desktop":            "[Desktop Entry]\nType=Application\nName=Editor\nExec=editor\n",
		"home/me/.local/share/applications/editor.desktop": "[Desktop Entry]\nHidden=true\n",
		"usr/share/applications/settings.desktop":          "[Desktop Entry]\nType=Application\nName=Settings\nExec=settings\nNoDisplay=true\n",
		"usr/share/applications/top.desktop":               "[Desktop Entry]\nType=Application\nName=Top\nExec=top\nTerminal=true\n",
		"usr/share/applications/panel.desktop":             "[Desktop Entry]\nType=Application\nName=Panel\nExec=panel\nOnlyShowIn=GNOME;\n",
		"usr/share/applications/site.desktop":              "[Desktop Entry]\nType=Link\nName=Site\nURL=https://example.com\n",
		"usr/share/applications/quoted.desktop": "[Desktop Entry]\nType=Application\nName=Quoted\\sApp\nIcon=/opt/quoted.png\n" +
			`Exec="/opt/My App/run" --name=%c "say \\"hi\\"" %%done %f %i` + "\n",
		"opt/quoted.png": "png",
		"usr/share/applications/kde4/okular.desktop": "[Desktop Entry]\nType=Application\nName=Okular\nExec=okular\nIcon=okular\n",
		"usr/share/pixmaps/okular.png":               "png",
		"var/lib/flatpak/app/org.example.Notes/export/org.example.Notes.desktop": "[Desktop Entry]\nType=Application\nName=Notes\n" +
			"Exec=/usr/bin/flatpak run org.example.Notes @@u %U @@\nIcon=org.example.Notes\n",
		"var/lib/flatpak/exports/share/icons/hicolor/512x512/apps/org.example.Notes.png":  "png",
		"var/lib/flatpak/exports/share/icons/hicolor/scalable/apps/org.example.Notes.svg": "svg",
		"usr/share/icons/hicolor/48x48/apps/gimp.png":                                     "png",
		"usr/share/icons/hicolor/256x256/apps/gimp.png":                                   "png",
		"usr/share/icons/hicolor/scalable/apps/gimp.svg":                                  "svg",
	}
	for path, text := range files {
		write(t, filepath.Join(root, path), text)
	}
	link(t, "/var/lib/flatpak/app/org.example.Notes/export/org.example.Notes.desktop",
		filepath.Join(root, "var/lib/flatpak/exports/share/applications/org.example.Notes.desktop"))
	link(t, outside, filepath.Join(root, "usr/share/applications/escape.desktop"))

	got := scanApps("dev", root, "/home/me")

	want := []App{
		{Machine: "dev", ID: "gimp", Name: "GIMP", Command: []string{"gimp-2.10"}, Icon: "/usr/share/icons/hicolor/scalable/apps/gimp.svg",
			WMClass: "gimp-2.10"},
		{Machine: "dev", ID: "kde4-okular", Name: "Okular", Command: []string{"okular"}, Icon: "/usr/share/pixmaps/okular.png"},
		{Machine: "dev", ID: "org.example.Notes", Name: "Notes", Command: []string{"/usr/bin/flatpak", "run", "org.example.Notes", "@@u", "@@"},
			Icon: "/var/lib/flatpak/exports/share/icons/hicolor/512x512/apps/org.example.Notes.png"},
		{Machine: "dev", ID: "quoted", Name: "Quoted App", Command: []string{"/opt/My App/run", "--name=Quoted App", `say "hi"`, "%done",
			"--icon", "/opt/quoted.png"}, Icon: "/opt/quoted.png"},
	}
	if !reflect.DeepEqual(got, want) {
		t.Errorf("got\n%+v\nwant\n%+v", got, want)
	}
}

func write(t *testing.T, path, text string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(text), 0o644); err != nil {
		t.Fatal(err)
	}
}

func link(t *testing.T, target, path string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(target, path); err != nil {
		t.Fatal(err)
	}
}
