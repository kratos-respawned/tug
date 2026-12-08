package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"syscall"
	"time"

	"tug/clock"
	"tug/hostchange"
	"tug/labels"
	"tug/x86"
)

const runc = "/usr/bin/runc"

func main() {
	if bundle, ok := bundleToCreate(os.Args[1:]); ok {
		refreshBoundFolders(bundle)
		if err := prepare(bundle); err != nil {
			fmt.Fprintln(os.Stderr, "tug-runc:", err)
			logFailure(os.Args[1:], err)
			os.Exit(1)
		}
	}
	if container, ok := containerToStart(os.Args[1:]); ok {
		addMacNames(container)
	}
	if container, ok := containerToDelete(os.Args[1:]); ok {
		askAgent("gone " + container)
	}
	err := syscall.Exec(runc, append([]string{runc}, os.Args[1:]...), os.Environ())
	fmt.Fprintln(os.Stderr, "tug-runc:", err)
	os.Exit(1)
}

// containerd shows Docker the last error in runc's log, so a refusal is written there as runc would.
func logFailure(args []string, err error) {
	for i, arg := range args {
		if arg == "--log" && i+1 < len(args) {
			line, _ := json.Marshal(map[string]string{"level": "error", "msg": "tug-runc: " + err.Error(), "time": time.Now().Format(time.RFC3339)})
			os.WriteFile(args[i+1], append(line, '\n'), 0o644)
		}
	}
}

func bundleToCreate(args []string) (string, bool) {
	command := ""
	bundle := "."
	for i := 0; i < len(args); i++ {
		switch arg := args[i]; {
		case command == "" && (arg == "create" || arg == "run"):
			command = arg
		case command != "" && (arg == "--bundle" || arg == "-b") && i+1 < len(args):
			bundle = args[i+1]
			i++
		case command != "" && len(arg) > 9 && arg[:9] == "--bundle=":
			bundle = arg[9:]
		}
	}
	return bundle, command != ""
}

func containerToStart(args []string) (string, bool) {
	for i, arg := range args {
		if arg == "start" && i+1 < len(args) {
			return args[len(args)-1], true
		}
	}
	return "", false
}

// With no container running nothing watches the Mac, so a folder replaced there in the last half second
// would still be cached, and a bind mount of it would answer ESTALE for the container's whole life.
func refreshBoundFolders(bundle string) {
	data, err := os.ReadFile(filepath.Join(bundle, "config.json"))
	if err != nil {
		return
	}
	var config struct {
		Mounts []struct{ Type, Source string }
	}
	if json.Unmarshal(data, &config) != nil {
		return
	}
	share, err := os.Open(hostchange.Share)
	if err != nil {
		return
	}
	defer share.Close()
	for _, mount := range config.Mounts {
		if mount.Type == "bind" {
			hostchange.Refresh(int(share.Fd()), mount.Source)
		}
	}
}

func prepare(bundle string) error {
	found, err := labels.Of(filepath.Base(bundle))
	if err != nil {
		return err
	}
	translator, err := x86.For(found)
	if err != nil {
		return err
	}
	path := filepath.Join(bundle, "config.json")
	data, err := os.ReadFile(path)
	if err != nil {
		return err
	}
	var config map[string]any
	decoder := json.NewDecoder(bytes.NewReader(data))
	decoder.UseNumber()
	if err := decoder.Decode(&config); err != nil {
		return err
	}
	linux, _ := config["linux"].(map[string]any)
	if linux == nil {
		return fmt.Errorf("%s has no linux section", path)
	}
	vm, err := theVM()
	if err != nil {
		return err
	}
	if err := keepOutOfTugRun(config, vm); err != nil {
		return err
	}
	if err := addClock(linux, found[clock.Label]); err != nil {
		return err
	}
	if translator == x86.QEMU && x86.FEXWorks() {
		addQEMU(config)
	}
	if found[guiLabel] == "true" {
		if err := addSession(config, bundle); err != nil {
			return err
		}
		if err := growShm(config); err != nil {
			return err
		}
	}
	data, err = json.Marshal(config)
	if err != nil {
		return err
	}
	return os.WriteFile(path, data, 0o600)
}

// dockerd gives every container a time namespace with no offset, so its clock can be moved while it runs.
// One that joins another container's processes joins its clock too, and tug.clock=none keeps the VM's.
func addClock(linux map[string]any, label string) error {
	var seconds int64
	if label != "" && label != clock.None {
		var err error
		if seconds, err = clock.Offset(label, time.Now()); err != nil {
			return fmt.Errorf("label %s: %w", clock.Label, err)
		}
	}
	namespaces, _ := linux["namespaces"].([]any)
	timeNamespace := map[string]any{"type": "time"}
	switch processes := namespaceOf(namespaces, "pid"); {
	case label == clock.None:
		timeNamespace = nil
	case processes != "":
		timeNamespace["path"] = strings.TrimSuffix(processes, "/pid") + "/time"
	case seconds != 0:
		linux["timeOffsets"] = map[string]any{"realtime": map[string]any{"secs": seconds, "nanosecs": 0}}
	}
	kept := withoutTimeNamespace(namespaces)
	if timeNamespace != nil {
		kept = append(kept, timeNamespace)
	}
	linux["namespaces"] = kept
	return nil
}

// binfmt_misc is one for the whole VM and runs FEX, which hands a program over to the QEMU it finds here.
// The container's /dev is its own, so the image is left as it was.
func addQEMU(config map[string]any) {
	mounts, _ := config["mounts"].([]any)
	config["mounts"] = append(mounts, map[string]any{
		"destination": x86.QEMUInContainer,
		"type":        "bind",
		"source":      x86.QEMUInVM,
		"options":     []any{"bind", "ro", "nosuid"},
	})
}

// The path of another container's namespace of this type that the container joins, if any.
func namespaceOf(namespaces []any, kind string) string {
	for _, namespace := range namespaces {
		if entry, _ := namespace.(map[string]any); entry["type"] == kind {
			path, _ := entry["path"].(string)
			return path
		}
	}
	return ""
}

func withoutTimeNamespace(namespaces []any) []any {
	kept := namespaces[:0]
	for _, namespace := range namespaces {
		if entry, _ := namespace.(map[string]any); entry["type"] != "time" {
			kept = append(kept, namespace)
		}
	}
	return kept
}
