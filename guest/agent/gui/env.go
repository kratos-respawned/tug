package gui

import "fmt"

// Where a session's sockets are inside the machine or container that uses them.
const (
	Inside     = "/run/tug/gui"
	InsideX11  = "/tmp/.X11-unix"
	x11Folder  = ".X11-unix"
	scaleOfMac = 2
)

// Env is the environment of a GUI program in session display n: the sockets, and the toolkits told to draw
// on the CPU and to prefer Wayland, falling back to X11.
func Env(display int, runtimeDir bool) []string {
	env := []string{
		fmt.Sprintf("WAYLAND_DISPLAY=%s/wayland-%d", Inside, display),
		fmt.Sprintf("DISPLAY=:%d", display),
		"PULSE_SERVER=unix:" + SoundFolder + "/native",
		"GDK_BACKEND=wayland,x11",
		"QT_QPA_PLATFORM=wayland;xcb",
		"GSK_RENDERER=cairo",
		"QT_QUICK_BACKEND=software",
		"MOZ_ENABLE_WAYLAND=1",
		"ELECTRON_OZONE_PLATFORM_HINT=auto",
		// Chromium's auto picks Wayland only in a Wayland session.
		"XDG_SESSION_TYPE=wayland",
		fmt.Sprintf("GDK_SCALE=%d", scaleOfMac),
		fmt.Sprintf("XCURSOR_SIZE=%d", 24*scaleOfMac),
	}
	if runtimeDir {
		env = append(env, "XDG_RUNTIME_DIR="+Inside)
	}
	return env
}
