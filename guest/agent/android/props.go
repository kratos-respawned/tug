package android

import (
	"os"
	"path/filepath"
	"strings"
)

// Inside Android: where its composer finds the instance's Wayland socket.
const runtimeInside = "/run/xdg"

// What Waydroid's make_base_props and make_prop write for a MAINLINE vendor with no GPU and no ashmem, then
// a development device's settings, then guest/android/props, which win.
var baseProps = []string{
	"sys.use_memfd=true",
	"ro.hardware.gralloc=default",
	"ro.hardware.egl=swiftshader",
	"debug.stagefright.ccodec=0",
	"ro.hardware.camera=v4l2",
	"ro.opengles.version=196610",
	"waydroid.updater.disabled=true",
	"ro.vndk.lite=true",
	"waydroid.stub_sensors_hal=1",
	"waydroid.xdg_runtime_dir=" + runtimeInside,
	"waydroid.pulse_runtime_path=" + runtimeInside + "/pulse",
	"waydroid.wayland_display=wayland-0",
	"persist.waydroid.multi_windows=true",
	// Waydroid's tools set this at each session or app launch; anything but none or Waydroid lets the
	// composer give every task its own window.
	"waydroid.active_apps=tug",
	"persist.waydroid.suspend=false",
	"ro.debuggable=1",
	"ro.adb.secure=0",
}

// props merges property lines, a later key replacing an earlier one in place.
func props(layers ...[]string) string {
	var order []string
	values := map[string]string{}
	for _, layer := range layers {
		for _, line := range layer {
			line = strings.TrimSpace(line)
			key, value, found := strings.Cut(line, "=")
			if !found || strings.HasPrefix(line, "#") {
				continue
			}
			if _, seen := values[key]; !seen {
				order = append(order, key)
			}
			values[key] = value
		}
	}
	var text strings.Builder
	for _, key := range order {
		text.WriteString(key + "=" + values[key] + "\n")
	}
	return text.String()
}

func writeProps(path string) error {
	tugProps, err := os.ReadFile(filepath.Join(tugLayer, "props"))
	if err != nil {
		return err
	}
	return os.WriteFile(path, []byte(props(baseProps, strings.Split(string(tugProps), "\n"))), 0o644)
}
