// Package android runs Android instances like browser tabs: Waydroid's LineageOS images mounted once and shared
// read-only by every instance, and per instance its own /data, binder devices, network, adb port and app session
// (research/android.md, 2.3 and 2.8).
package android

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
)

const (
	// On the data disk: the images and each instance's /data outlive the VM's fresh root disk.
	home = "/var/lib/tug/android"
	// Mounts, binder devices and sockets, made again at every boot.
	runtime = "/run/tug/android"
	// The Mac's adb ports start here, clear of the emulator's 5554 to 5585.
	firstAdbPort = 15565
	adbdPort     = 5555
	DefaultName  = "android"
)

type Instance struct {
	Name string `json:"name"`
	// Gives the instance its address on the bridge and its adb port on the Mac; the lowest one free at creation.
	Slot int `json:"slot"`
	// Booted again when the VM boots: set by start, cleared by stop.
	Running bool `json:"running"`
}

type Info struct {
	Name        string `json:"name"`
	State       string `json:"state"`
	Address     string `json:"address"`
	AdbPort     int    `json:"adbPort"`
	MemoryBytes int64  `json:"memoryBytes,omitempty"`
}

var validName = regexp.MustCompile(`^[a-z0-9][a-z0-9-]{0,30}$`)

func (i Instance) AdbPort() int        { return firstAdbPort + i.Slot }
func (i Instance) address() string     { return fmt.Sprintf("%s.%d", subnet, 2+i.Slot) }
func (i Instance) directory() string   { return filepath.Join(home, "instances", i.Name) }
func (i Instance) runtimeDir() string  { return filepath.Join(runtime, "instances", i.Name) }
func (i Instance) cgroup() string      { return "/android/" + i.Name }
func (i Instance) cgroupFiles() string { return "/sys/fs/cgroup" + i.cgroup() }
func (i Instance) containerID() string { return "android-" + i.Name }

func load(name string) (Instance, error) {
	var instance Instance
	if !validName.MatchString(name) {
		return instance, fmt.Errorf("no Android named %s", name)
	}
	data, err := os.ReadFile(filepath.Join(home, "instances", name, "instance.json"))
	if os.IsNotExist(err) {
		return instance, fmt.Errorf("no Android named %s", name)
	}
	if err != nil {
		return instance, err
	}
	return instance, json.Unmarshal(data, &instance)
}

// loadOrCreate makes an instance the first time its name is started, in the lowest free slot.
func loadOrCreate(name string) (Instance, error) {
	if instance, err := load(name); err == nil || !validName.MatchString(name) {
		return instance, err
	}
	instance := Instance{Name: name, Slot: freeSlot(all())}
	if err := os.MkdirAll(filepath.Join(instance.directory(), "data"), 0o771); err != nil {
		return instance, err
	}
	return instance, instance.save()
}

func freeSlot(instances []Instance) int {
	taken := map[int]bool{}
	for _, instance := range instances {
		taken[instance.Slot] = true
	}
	slot := 0
	for taken[slot] {
		slot++
	}
	return slot
}

func (i Instance) save() error {
	data, err := json.Marshal(i)
	if err != nil {
		return err
	}
	path := filepath.Join(i.directory(), "instance.json")
	if err := os.WriteFile(path+".new", data, 0o600); err != nil {
		return err
	}
	return os.Rename(path+".new", path)
}

func all() []Instance {
	entries, _ := os.ReadDir(filepath.Join(home, "instances"))
	instances := []Instance{}
	for _, entry := range entries {
		if instance, err := load(entry.Name()); err == nil {
			instances = append(instances, instance)
		}
	}
	sort.Slice(instances, func(a, b int) bool { return instances[a].Name < instances[b].Name })
	return instances
}

func (i Instance) info() Info {
	info := Info{Name: i.Name, State: "stopped", Address: i.address(), AdbPort: i.AdbPort()}
	if _, ok := runningPid(i.Name); ok {
		info.State = "running"
		if frozen, _ := os.ReadFile(filepath.Join(i.cgroupFiles(), "cgroup.freeze")); strings.TrimSpace(string(frozen)) == "1" {
			info.State = "frozen"
		}
		text, _ := os.ReadFile(filepath.Join(i.cgroupFiles(), "memory.current"))
		info.MemoryBytes, _ = strconv.ParseInt(strings.TrimSpace(string(text)), 10, 64)
	}
	return info
}
