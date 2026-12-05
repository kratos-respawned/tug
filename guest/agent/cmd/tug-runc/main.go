package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"syscall"
	"time"

	"tug/clock"
	"tug/hostchange"
)

const runc = "/usr/bin/runc"

func main() {
	if bundle, ok := bundleToCreate(os.Args[1:]); ok {
		refreshBoundFolders(bundle)
		if err := addClock(bundle); err != nil {
			fmt.Fprintln(os.Stderr, "tug-runc:", err)
			os.Exit(1)
		}
	}
	if container, ok := containerToStart(os.Args[1:]); ok {
		addMacNames(container)
	}
	err := syscall.Exec(runc, append([]string{runc}, os.Args[1:]...), os.Environ())
	fmt.Fprintln(os.Stderr, "tug-runc:", err)
	os.Exit(1)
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
	var config struct{ Mounts []struct{ Type, Source string } }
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

func addClock(bundle string) error {
	value, err := clock.ContainerLabel(filepath.Base(bundle))
	if err != nil || value == "" {
		return err
	}
	offset, err := clock.Offset(value, time.Now())
	if err != nil {
		return fmt.Errorf("label %s: %w", clock.Label, err)
	}
	return setTimeOffset(filepath.Join(bundle, "config.json"), offset)
}

func setTimeOffset(path string, seconds int64) error {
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
	namespaces, _ := linux["namespaces"].([]any)
	linux["namespaces"] = append(withoutTimeNamespace(namespaces), map[string]any{"type": "time"})
	linux["timeOffsets"] = map[string]any{"realtime": map[string]any{"secs": seconds, "nanosecs": 0}}
	data, err = json.Marshal(config)
	if err != nil {
		return err
	}
	return os.WriteFile(path, data, 0o600)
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
