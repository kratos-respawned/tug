package main

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"testing"
)

func TestKeepStoppedContainersDown(t *testing.T) {
	containers := t.TempDir()
	saved := func(name string, running, startedBefore, stoppedByHand bool) {
		os.MkdirAll(filepath.Join(containers, name), 0o700)
		config := fmt.Sprintf(`{"State":{"Running":%t,"ExitCode":143,"FinishedAt":"2026-12-07T19:00:50.553284129Z"},`+
			`"ID":"%s","Name":"/%s","Config":{"Labels":{"com.docker.compose.service":"%s"}},`+
			`"HasBeenStartedBefore":%t,"HasBeenManuallyStopped":%t}`, running, name, name, name, startedBefore, stoppedByHand)
		os.WriteFile(filepath.Join(containers, name, "config.v2.json"), []byte(config), 0o600)
	}
	saved("stopped-by-hand", false, true, true)
	saved("running-when-the-vm-crashed", true, true, false)
	saved("stopped-with-the-vm", false, true, false)
	saved("signalled-by-hand-then-the-vm-crashed", true, true, true)
	saved("created-never-started", false, false, false)

	keepStoppedContainersDown(containers)

	want := map[string]bool{
		"stopped-by-hand":                       false,
		"running-when-the-vm-crashed":           true,
		"stopped-with-the-vm":                   true,
		"signalled-by-hand-then-the-vm-crashed": true,
		"created-never-started":                 false,
	}
	for name, startedBefore := range want {
		content, _ := os.ReadFile(filepath.Join(containers, name, "config.v2.json"))
		var config struct {
			ID                   string
			State                struct{ ExitCode int }
			Config               struct{ Labels map[string]string }
			HasBeenStartedBefore bool
		}
		if err := json.Unmarshal(content, &config); err != nil {
			t.Fatalf("%s: %v", name, err)
		}
		if config.HasBeenStartedBefore != startedBefore {
			t.Errorf("%s: dockerd would restart it: %t, want %t", name, config.HasBeenStartedBefore, startedBefore)
		}
		if config.ID != name || config.State.ExitCode != 143 || config.Config.Labels["com.docker.compose.service"] != name {
			t.Errorf("%s: lost the rest of its config: %s", name, content)
		}
	}
}
