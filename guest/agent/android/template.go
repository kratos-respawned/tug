package android

import (
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
)

// The /data an image's first boot leaves, copied into every new instance of that image: a plain copy, because
// it is about 13 MB and the data disk's ext4 has no reflinks.
func templateDir() string {
	version := ""
	for _, wanted := range images {
		var chosen release
		data, _ := os.ReadFile(filepath.Join(home, "images", wanted.kind+".json"))
		json.Unmarshal(data, &chosen)
		version += fmt.Sprintf("%.12s", chosen.SHA256)
	}
	return filepath.Join(home, "templates", version)
}

func hasTemplate() bool {
	_, err := os.Stat(templateDir())
	return err == nil
}

// Without a template the folder starts empty and Android sets it up on its first boot.
func copyTemplate(data string) error {
	if err := os.MkdirAll(data, 0o771); err != nil || !hasTemplate() {
		return err
	}
	return copyTree(templateDir(), data)
}

// makeTemplate copies a frozen instance's /data as a power cut would leave it, which Android recovers from. The
// device's own Android ID key is left out, so each copy makes its own.
func makeTemplate(i Instance) error {
	partial := templateDir() + ".new"
	os.RemoveAll(partial)
	if err := os.MkdirAll(partial, 0o771); err != nil {
		return err
	}
	if err := copyTree(i.data(), partial); err != nil {
		return err
	}
	os.Remove(filepath.Join(partial, "system", "users", "0", "settings_ssaid.xml"))
	return os.Rename(partial, templateDir())
}

func copyTree(from, to string) error {
	if output, err := exec.Command("cp", "-a", from+"/.", to).CombinedOutput(); err != nil {
		return fmt.Errorf("copy %s: %s", from, output)
	}
	return nil
}
