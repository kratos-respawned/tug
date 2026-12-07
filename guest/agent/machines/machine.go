// Package machines runs persistent distros with their own init as runc containers in the VM (research/linux-gui-plan.md, 2.2).
package machines

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"

	"tug/clock"
)

// On the data disk, so machines outlive the VM's fresh root disk and docker system prune alike.
const home = "/var/lib/tug/machines"

type Machine struct {
	Name  string `json:"name"`
	Image string `json:"image"`
	Arch  string `json:"arch"`
	User  string `json:"user"`
	Clock string `json:"clock,omitempty"`
	// Started again when the VM boots: set by start, cleared by stop and by the machine shutting itself down.
	Running bool `json:"running"`
}

type Info struct {
	Name          string `json:"name"`
	Image         string `json:"image"`
	Arch          string `json:"arch"`
	User          string `json:"user"`
	State         string `json:"state"`
	Clock         string `json:"clock,omitempty"`
	OffsetSeconds int64  `json:"offsetSeconds"`
	MemoryBytes   int64  `json:"memoryBytes,omitempty"`
}

var validName = regexp.MustCompile(`^[a-z0-9][a-z0-9-]{0,62}$`)

func directory(name string) string { return filepath.Join(home, name) }

func load(name string) (Machine, error) {
	var machine Machine
	if !validName.MatchString(name) {
		return machine, fmt.Errorf("no machine named %s", name)
	}
	data, err := os.ReadFile(filepath.Join(directory(name), "machine.json"))
	if os.IsNotExist(err) {
		return machine, fmt.Errorf("no machine named %s", name)
	}
	if err != nil {
		return machine, err
	}
	return machine, json.Unmarshal(data, &machine)
}

func (m Machine) save() error {
	data, err := json.Marshal(m)
	if err != nil {
		return err
	}
	path := filepath.Join(directory(m.Name), "machine.json")
	if err := os.WriteFile(path+".new", data, 0o600); err != nil {
		return err
	}
	return os.Rename(path+".new", path)
}

// A machine still being created has a folder but no record yet, and is left out.
func all() []Machine {
	entries, _ := os.ReadDir(home)
	machines := []Machine{}
	for _, entry := range entries {
		if machine, err := load(entry.Name()); err == nil {
			machines = append(machines, machine)
		}
	}
	sort.Slice(machines, func(i, j int) bool { return machines[i].Name < machines[j].Name })
	return machines
}

func (m Machine) info() Info {
	info := Info{Name: m.Name, Image: m.Image, Arch: m.Arch, User: m.User, State: "stopped", Clock: m.Clock}
	if pid, ok := runningPid(m.Name); ok {
		info.State = "running"
		info.OffsetSeconds, _ = clock.Current(pid)
		info.MemoryBytes = memoryOf(m.Name)
	} else if m.Clock != "" {
		info.OffsetSeconds, _ = clock.Offset(m.Clock, time.Now())
	}
	return info
}

func memoryOf(name string) int64 {
	text, _ := os.ReadFile(filepath.Join(cgroupOf(name), "memory.current"))
	bytes, _ := strconv.ParseInt(strings.TrimSpace(string(text)), 10, 64)
	return bytes
}

func cgroupOf(name string) string { return "/sys/fs/cgroup/machines/" + name }

// The image family picks the Dockerfile that adds an init system, sudo and the user to an official image.
func familyOf(image string) (string, error) {
	repository := image
	if at := strings.IndexByte(repository, '@'); at >= 0 {
		repository = repository[:at]
	}
	if colon := strings.LastIndexByte(repository, ':'); colon > strings.LastIndexByte(repository, '/') {
		repository = repository[:colon]
	}
	switch repository[strings.LastIndexByte(repository, '/')+1:] {
	case "ubuntu", "debian":
		return "debian", nil
	case "fedora":
		return "fedora", nil
	case "alpine":
		return "alpine", nil
	case "archlinux":
		return "arch", nil
	}
	return "", fmt.Errorf("%s is not a supported image: use ubuntu, debian, fedora, alpine or archlinux", image)
}
