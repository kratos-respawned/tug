package main

import (
	"os"
	"strconv"
	"strings"
	"time"
)

// A minute in which the data disk moved less than this is a quiet one: work has stopped. The trial's
// stack moved 24 MiB a minute while idle, and hundreds while working.
const quietDiskBytes = 64 << 20

// Once a minute, give the Mac back what work left behind: memory always, disk space only in a quiet
// minute, so trimming never competes with a container's writes.
func keepHandingBack() {
	moved := diskBytesMoved()
	settled := scatteredFreeBytes()
	for range time.Tick(time.Minute) {
		now := diskBytesMoved()
		quiet := now-moved < quietDiskBytes
		moved = now
		settled = returnFreeMemory(quiet, settled)
		if quiet {
			trim("/data")
		}
	}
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
