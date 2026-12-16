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

// On the data disk: the images and each instance's /data outlive the VM's fresh root disk.
var home = "/var/lib/tug/android"

const (
	// Mounts, binder devices and sockets, made again at every boot.
	runtime = "/run/tug/android"
	// The Mac's adb ports start here, clear of the emulator's 5554 to 5585.
	firstAdbPort = 15565
	adbPortStep  = 100
	adbPortTries = 8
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

func (i Instance) AdbPort() int      { return firstAdbPort + i.Slot }
func (i Instance) address() string   { return fmt.Sprintf("%s.%d", subnet, 2+i.Slot) }
func (i Instance) directory() string { return filepath.Join(home, "instances", i.Name) }
func (i Instance) data() string      { return filepath.Join(i.directory(), "data") }

// What runs is named by its slot, which an instance keeps for life, not by its name, which a spare gets only when
// it is handed out.
func (i Instance) slotName() string    { return "slot" + strconv.Itoa(i.Slot) }
func (i Instance) runtimeDir() string  { return filepath.Join(runtime, "slots", i.slotName()) }
func (i Instance) cgroup() string      { return "/android/" + i.slotName() }
func (i Instance) cgroupFiles() string { return "/sys/fs/cgroup" + i.cgroup() }
func (i Instance) containerID() string { return "android-" + i.slotName() }

func load(name string) (Instance, error) {
	if !validName.MatchString(name) {
		return Instance{}, fmt.Errorf("no Android named %s", name)
	}
	return read(name)
}

func read(name string) (Instance, error) {
	var instance Instance
	data, err := os.ReadFile(filepath.Join(home, "instances", name, "instance.json"))
	if os.IsNotExist(err) {
		return instance, fmt.Errorf("no Android named %s", name)
	}
	if err != nil {
		return instance, err
	}
	return instance, json.Unmarshal(data, &instance)
}

// create makes an instance in the lowest free slot, its /data a copy of the image's first boot once there is one.
func create(name string) (Instance, error) {
	instance := Instance{Name: name, Slot: freeSlot(all())}
	if err := copyTemplate(instance.data()); err != nil {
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

// all includes the spare, so its slot is never given to another instance.
func all() []Instance {
	entries, _ := os.ReadDir(filepath.Join(home, "instances"))
	instances := []Instance{}
	for _, entry := range entries {
		if instance, err := read(entry.Name()); err == nil {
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
		info.AdbPort = publishedAdbPort(i.Name)
		if frozen, _ := os.ReadFile(filepath.Join(i.cgroupFiles(), "cgroup.freeze")); strings.TrimSpace(string(frozen)) == "1" {
			info.State = "frozen"
		}
		info.MemoryBytes = memoryUse(i)
	}
	return info
}
