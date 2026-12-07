package main

import (
	"encoding/json"
	"log"
	"os"
	"path/filepath"
)

// dockerd restarts an always container on its own start even if the user stopped it, but never one not started before.
func keepStoppedContainersDown(containers string) {
	configs, _ := filepath.Glob(filepath.Join(containers, "*", "config.v2.json"))
	for _, config := range configs {
		if err := keepDownIfStoppedByHand(config); err != nil {
			log.Printf("%s: %v", config, err)
		}
	}
}

func keepDownIfStoppedByHand(config string) error {
	content, err := os.ReadFile(config)
	if err != nil {
		return err
	}
	var saved struct {
		State                  struct{ Running bool }
		HasBeenStartedBefore   bool
		HasBeenManuallyStopped bool
	}
	if err := json.Unmarshal(content, &saved); err != nil {
		return err
	}
	if saved.State.Running || !saved.HasBeenManuallyStopped || !saved.HasBeenStartedBefore {
		return nil
	}
	var fields map[string]json.RawMessage
	if err := json.Unmarshal(content, &fields); err != nil {
		return err
	}
	fields["HasBeenStartedBefore"] = json.RawMessage("false")
	edited, err := json.Marshal(fields)
	if err != nil {
		return err
	}
	if err := os.WriteFile(config+".tug", edited, 0o600); err != nil {
		return err
	}
	return os.Rename(config+".tug", config)
}
