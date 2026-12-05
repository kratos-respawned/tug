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
	own := make([]bool, len(targets))
	var fixed []string
	for i, target := range targets {
		if own[i] = clock.Own(target.State.Pid); !own[i] {
			if kind == "container" {
				return "", fmt.Errorf("%s shares the VM's clock (label %s=%s, or the host's processes), so its clock cannot change", target.Name, clock.Label, clock.None)
			}
			fixed = append(fixed, target.Name+" shares the VM's clock, not changed")
			continue
		}
		value := when
		if when == "reset" {
			value = target.Config.Labels[clock.Label]
			if value == "" {
				value = "+0s"
			}
		}
		if offsets[i], err = clock.Offset(value, now); err != nil {
			return "", err
		}
	}
	// Offsets are worked out first so the containers of a project change within the same second.
	var changed []string
	for i, target := range targets {
		if !own[i] {
			continue
		}
		if err := clock.Set(target.State.Pid, offsets[i]); err != nil {
			return "", fmt.Errorf("%s: %w", target.Name, err)
		}
		changed = append(changed, fmt.Sprintf("%s %d", target.Name, offsets[i]))
	}
	changed = append(changed, fixed...)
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
