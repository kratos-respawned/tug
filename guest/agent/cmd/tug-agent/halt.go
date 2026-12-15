package main

import (
	"log"
	"os"
	"strconv"
	"time"

	"golang.org/x/sys/unix"

	"tug/android"
	"tug/machines"
)

// Not busybox init's halt, which waits a fixed time between its kill signals.
func prepareHalt(services *services) {
	start := time.Now()
	machines.StopAll()
	android.StopAll()
	services.stop()
	log.Printf("halt: services stopped after %v", time.Since(start))
	killEverythingElse()
	unix.Sync()
	for _, mount := range []string{"/Users", "/var/lib/docker", "/var/lib/containerd", "/var/lib/tug", "/data"} {
		if unix.Unmount(mount, 0) != nil {
			unix.Unmount(mount, unix.MNT_DETACH)
		}
	}
	unix.Sync()
	log.Printf("halt: disks flushed after %v", time.Since(start))
}

func powerOff() {
	log.Print(unix.Reboot(unix.LINUX_REBOOT_CMD_POWER_OFF))
}

func killEverythingElse() {
	entries, _ := os.ReadDir("/proc")
	self := os.Getpid()
	for _, entry := range entries {
		if pid, err := strconv.Atoi(entry.Name()); err == nil && pid != 1 && pid != self {
			unix.Kill(pid, unix.SIGKILL)
		}
	}
}
