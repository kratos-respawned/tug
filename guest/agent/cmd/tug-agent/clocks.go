package main

import (
	"fmt"
	"strings"
	"time"

	"tug/clock"
)

func changeClocks(when, kind, name string) (string, error) {
	targets, err := chooseContainers(kind, name)
	if err != nil {
		return "", err
	}
	now := time.Now()
	offsets := make([]int64, len(targets))
	for i, target := range targets {
		label := target.Config.Labels[clock.Label]
		if label == "" {
			return "", fmt.Errorf("%s was started without a %s label, so its clock cannot change; recreate it with the label %s=+0s", target.Name, clock.Label, clock.Label)
		}
		value := when
		if when == "reset" {
			value = label
		}
		if offsets[i], err = clock.Offset(value, now); err != nil {
			return "", err
		}
	}
	// Offsets are worked out first so the containers of a project change within the same second.
	var changed []string
	for i, target := range targets {
		if err := clock.Set(target.State.Pid, offsets[i]); err != nil {
			return "", fmt.Errorf("%s: %w", target.Name, err)
		}
		changed = append(changed, fmt.Sprintf("%s %d", target.Name, offsets[i]))
	}
	return strings.Join(changed, "\n"), nil
}

func chooseContainers(kind, name string) ([]container, error) {
	switch kind {
	case "container":
		found, err := inspect(name)
		if err != nil {
			return nil, err
		}
		if !found.State.Running {
			return nil, fmt.Errorf("%s is not running", name)
		}
		return []container{found}, nil
	case "project":
		found, err := running("com.docker.compose.project=" + name)
		if err == nil && len(found) == 0 {
			err = fmt.Errorf("no running containers in compose project %s", name)
		}
		return found, err
	}
	return nil, fmt.Errorf("unknown target %q", kind)
}
