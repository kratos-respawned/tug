package main

import (
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

// A minute in which the data disk moved less than this is a quiet one: work has stopped. The trial's
// stack moved 24 MiB a minute while idle, and hundreds while working.
const quietDiskBytes = 64 << 20

// Bind mounts are quiet below this many requests a minute. A find over a node_modules of 44,000 files
// sends 25,000 and a tar of it 250,000; an idle VM sends none.
const quietBindRequests = 1000

// Once a minute, give the Mac back what work left behind: memory always, disk space only in a quiet
// minute, so trimming never competes with a container's writes.
func keepHandingBack() {
	moved := diskBytesMoved()
	requests := bindMountRequests()
	settled := scatteredFreeBytes()
	for range time.Tick(time.Minute) {
		nowMoved, nowRequests := diskBytesMoved(), bindMountRequests()
		diskQuiet := nowMoved-moved < quietDiskBytes
		bindsQuiet := nowRequests-requests < quietBindRequests
		moved, requests = nowMoved, nowRequests
		settled = returnFreeMemory(diskQuiet, bindsQuiet, settled)
		if diskQuiet {
			trim("/data")
		}
	}
}

// Requests sent to the Mac's shared folders, from the counter the guest kernel keeps per virtio-fs device.
func bindMountRequests() int64 {
	files, _ := filepath.Glob("/sys/fs/virtiofs/*/requests")
	var total int64
	for _, file := range files {
		text, _ := os.ReadFile(file)
		count, _ := strconv.ParseInt(strings.TrimSpace(string(text)), 10, 64)
		total += count
	}
	return total
}

// Fields 3 and 7 of /sys/block/<disk>/stat are sectors read and written, in 512 byte units.
func diskBytesMoved() int64 {
	stat, err := os.ReadFile("/sys/block/vdb/stat")
	if err != nil {
		return 0
	}
	fields := strings.Fields(string(stat))
	if len(fields) < 7 {
		return 0
	}
	read, _ := strconv.ParseInt(fields[2], 10, 64)
	written, _ := strconv.ParseInt(fields[6], 10, 64)
	return (read + written) * 512
}
