package main

import (
	"fmt"
	"slices"
	"strings"
	"testing"
)

const (
	tugDevice    = 40
	framesDevice = 41
	runDevice    = 27
	diskDevice   = 254
	procDevice   = 4
)

// A VM like Tug's: /run/tug on its own tmpfs inside /run with the frames share inside it, a GUI container's session, a local volume that binds
// /run/tug/gui, and one that binds all of /run recursively.
var testVM = vmFolders{
	tugDevices: []uint64{tugDevice, framesDevice},
	tugMounts:  []string{"/run/tug", "/var/lib/docker/volumes/sessions/_data", "/var/lib/docker/volumes/run/_data/tug"},
	device: func(path string) (uint64, error) {
		path = strings.Replace(path, "/var/run/", "/run/", 1)
		switch {
		case path == "/run/tug/frames" || strings.HasPrefix(path, "/run/tug/frames/"):
			return framesDevice, nil
		case path == "/run/tug" || strings.HasPrefix(path, "/run/tug/"),
			strings.HasPrefix(path, "/var/lib/docker/volumes/sessions/_data"),
			strings.HasPrefix(path, "/proc/812/root/tmp/.X11-unix"),
			strings.HasPrefix(path, "/proc/812/root/run/tug/gui"):
			return tugDevice, nil
		case path == "/run" || strings.HasPrefix(path, "/run/"), strings.HasPrefix(path, "/var/lib/docker/volumes/run/_data"):
			return runDevice, nil
		case path == "/proc" || strings.HasPrefix(path, "/proc/"):
			return procDevice, nil
		case strings.HasPrefix(path, "/nowhere"):
			return 0, fmt.Errorf("%s: no such file", path)
		}
		return diskDevice, nil
	},
	realPath: func(path string) (string, error) {
		if path == "/var/run" || strings.HasPrefix(path, "/var/run/") {
			return "/run" + strings.TrimPrefix(path, "/var/run"), nil
		}
		return path, nil
	},
}

func bundleWith(mounts ...map[string]any) map[string]any {
	list := []any{
		map[string]any{"destination": "/proc", "type": "proc", "source": "proc"},
		map[string]any{"destination": "/etc/hosts", "type": "bind", "source": "/var/lib/docker/containers/c1/hosts", "options": []any{"rbind", "rprivate"}},
	}
	for _, mount := range mounts {
		list = append(list, mount)
	}
	return map[string]any{"mounts": list, "linux": map[string]any{"maskedPaths": []any{"/proc/kcore"}}}
}

// What docker run -v source:destination and --mount type=bind,bind-recursive=disabled ask runc for.
func dashV(source, destination string) map[string]any {
	return map[string]any{"destination": destination, "type": "bind", "source": source, "options": []any{"rbind", "rprivate"}}
}

func notRecursive(source, destination string) map[string]any {
	return map[string]any{"destination": destination, "type": "bind", "source": source, "options": []any{"bind", "rprivate"}}
}

func TestBindsIntoTugRunAreRefused(t *testing.T) {
	for _, attempt := range []map[string]any{
		dashV("/run/tug/gui", "/x"),
		dashV("/run/tug", "/x"),
		dashV("/run/tug/gui.sock", "/gui.sock"),
		dashV("/run/tug/machines", "/x"),
		dashV("/run/tug/frames", "/x"),
		notRecursive("/var/run/tug/frames/s1-3-800x600", "/canvas"),
		notRecursive("/run/tug/gui/containers/s3/wayland-0", "/tmp/wayland-0"),
		dashV("/var/run/tug/gui/machines/dev", "/x"),
		dashV("/var/lib/docker/volumes/sessions/_data", "/x"),
		dashV("/proc/812/root/tmp/.X11-unix", "/tmp/.X11-unix"),
		dashV("/proc/812/root/run/tug/gui", "/x"),
	} {
		config := bundleWith(dashV("/Users/me/src", "/src"), attempt)
		if err := keepOutOfTugRun(config, testVM); err == nil || !strings.Contains(err.Error(), attempt["source"].(string)) {
			t.Errorf("bind of %s: got %v, want it refused by name", attempt["source"], err)
		}
	}
}

func TestBindsAboveTugRunHideIt(t *testing.T) {
	config := bundleWith(
		dashV("/", "/host"),
		dashV("/var/run", "/hostrun"),
		dashV("/var/lib/docker/volumes/run/_data", "/fromvolume"),
		notRecursive("/", "/flat"),
		dashV("/Users", "/Users"),
		dashV("/var/run/docker.sock", "/var/run/docker.sock"),
		dashV("/proc", "/host/proc"),
		dashV("/nowhere", "/gone"),
	)
	if err := keepOutOfTugRun(config, testVM); err != nil {
		t.Fatal(err)
	}
	masked := config["linux"].(map[string]any)["maskedPaths"].([]any)
	want := []any{"/proc/kcore", "/host/run/tug", "/host/var/lib/docker/volumes/sessions/_data", "/host/var/lib/docker/volumes/run/_data/tug",
		"/hostrun/tug", "/fromvolume/tug"}
	if !slices.Equal(masked, want) {
		t.Errorf("masked %v, want %v", masked, want)
	}
}
