package main

import (
	"bufio"
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"syscall"

	"golang.org/x/sys/unix"
)

// Tug's own sockets and every app session's live here, on a file system of their own that boot mounts.
const tugRun = "/run/tug"

// The VM's file systems as tug-runc sees them, to tell whether a bind mount reaches Tug's run folder.
type vmFolders struct {
	// The run folder's tmpfs and the app window frames share mounted inside it.
	tugDevices []uint64
	// Every place the run folder is mounted: tugRun, and any copy of it bound elsewhere, such as a volume.
	tugMounts []string
	device    func(path string) (uint64, error)
	realPath  func(path string) (string, error)
}

func theVM() (vmFolders, error) {
	device := func(path string) (uint64, error) {
		var stat syscall.Stat_t
		err := syscall.Stat(path, &stat)
		return stat.Dev, err
	}
	tugDevice, err := device(tugRun)
	if err != nil {
		return vmFolders{}, err
	}
	tugDevices := []uint64{tugDevice}
	if framesDevice, err := device(filepath.Join(tugRun, "frames")); err == nil && framesDevice != tugDevice {
		tugDevices = append(tugDevices, framesDevice)
	}
	tugMounts, err := mountsOf(tugDevices)
	return vmFolders{tugDevices, tugMounts, device, filepath.EvalSymlinks}, err
}

func mountsOf(devices []uint64) ([]string, error) {
	file, err := os.Open("/proc/self/mountinfo")
	if err != nil {
		return nil, err
	}
	defer file.Close()
	var wanted []string
	for _, device := range devices {
		wanted = append(wanted, fmt.Sprintf("%d:%d", unix.Major(device), unix.Minor(device)))
	}
	var found []string
	lines := bufio.NewScanner(file)
	for lines.Scan() {
		if fields := strings.Fields(lines.Text()); len(fields) > 4 && slices.Contains(wanted, fields[2]) {
			found = append(found, unescapeMountPath(fields[4]))
		}
	}
	return found, lines.Err()
}

func unescapeMountPath(path string) string {
	return strings.NewReplacer(`\040`, " ", `\011`, "\t", `\012`, "\n", `\134`, `\`).Replace(path)
}

// keepOutOfTugRun refuses a bind mount whose source is in Tug's run folder, through whatever path or copy, and
// hides the folder where a recursive bind of a folder above it would bring it in. Tug adds a session's own
// sockets after this.
func keepOutOfTugRun(config map[string]any, vm vmFolders) error {
	mounts, _ := config["mounts"].([]any)
	var hidden []any
	for _, entry := range mounts {
		mount, _ := entry.(map[string]any)
		source, _ := mount["source"].(string)
		destination, _ := mount["destination"].(string)
		options := stringsOf(mount["options"])
		if mount["type"] != "bind" && !slices.Contains(options, "bind") && !slices.Contains(options, "rbind") {
			continue
		}
		// The kernel follows /proc/<pid>/root into another container's files, so the device is asked of the path itself.
		if device, err := vm.device(source); err == nil && slices.Contains(vm.tugDevices, device) {
			return fmt.Errorf("bind source %s is in the VM's %s, which holds Tug's own sockets; a container cannot mount it", source, tugRun)
		}
		real, err := vm.realPath(source)
		if err != nil || !slices.Contains(options, "rbind") {
			continue
		}
		for _, inside := range vm.tugMounts {
			if below, err := filepath.Rel(real, inside); err == nil && below != "." && !strings.HasPrefix(below, "..") {
				hidden = append(hidden, filepath.Join(destination, below))
			}
		}
	}
	if len(hidden) > 0 {
		linux, _ := config["linux"].(map[string]any)
		masked, _ := linux["maskedPaths"].([]any)
		linux["maskedPaths"] = append(masked, hidden...)
	}
	return nil
}

func stringsOf(value any) []string {
	list, _ := value.([]any)
	var found []string
	for _, item := range list {
		if text, ok := item.(string); ok {
			found = append(found, text)
		}
	}
	return found
}
