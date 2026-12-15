package main

import (
	"bufio"
	"os"
	"strconv"
	"strings"

	"golang.org/x/sys/unix"
)

const (
	compactionGrowth = 64 << 20
	smallestReclaim  = 64 << 20
)

// The Mac gets guest memory back only in free blocks of the order tugd sets on the kernel command line.
var handBackOrder = func() int {
	text, _ := os.ReadFile("/sys/module/page_reporting/parameters/page_reporting_order")
	order, _ := strconv.Atoi(strings.TrimSpace(string(text)))
	return order
}()

// The page cache only shrinks under memory pressure, which a mostly empty guest never feels, and the
// Mac caches the same files itself. During disk work only the cold part goes. During work on bind mounts
// none goes: the kernel takes the cold part from what was read last, which is what the next run of a
// tar or npm reads again. Once the disk and the bind mounts are quiet, all of it that no process maps
// goes; drop_caches finds the mapped pages itself, which /proc/meminfo cannot, because its Mapped also
// counts files mapped through a DAX share, which take no page cache. Freed memory lies in pieces between
// pages still in use, which compaction moves together once compactionGrowth has scattered. A run costs 3
// to 5 ms of CPU when it finds nothing to move, so the only waste worth avoiding is one every minute: a
// run in a quiet minute that moved less than compactionGrowth sets a floor, and the next waits until
// compactionGrowth more has scattered above it. Only a minute quiet on the disk, the bind mounts and in
// memory sets the floor, because a run during work, such as an Android boot, cannot move what the work
// holds, and a floor from then would keep the Mac paying after it.
func returnFreeMemory(diskQuiet, bindsQuiet, memoryQuiet bool, floor int64) int64 {
	quiet := diskQuiet && bindsQuiet
	memory := memoryInfo()
	if quiet && memory["Active(file)"]+memory["Inactive(file)"] > smallestReclaim {
		writeControl("/proc/sys/vm/drop_caches", "1")
	} else if bindsQuiet && memory["Inactive(file)"] > smallestReclaim {
		writeControl("/sys/fs/cgroup/memory.reclaim", strconv.FormatInt(memory["Inactive(file)"], 10))
	}
	scattered := scatteredFreeBytes()
	if scattered > floor+compactionGrowth {
		writeControl("/proc/sys/vm/compact_memory", "1")
		return floorAfterCompaction(floor, scattered, scatteredFreeBytes(), quiet && memoryQuiet)
	}
	return min(floor, scattered)
}

func floorAfterCompaction(floor, before, after int64, allQuiet bool) int64 {
	switch {
	case !allQuiet:
		return floor
	case before-after < compactionGrowth:
		return after
	default:
		return 0
	}
}

// Total less available: what processes and the kernel hold, without page cache that could be dropped.
func usedMemory() int64 {
	memory := memoryInfo()
	return memory["MemTotal"] - memory["MemAvailable"]
}

// memory.reclaim answers EAGAIN when it freed less than asked. os.WriteFile then waits for the file
// to become writable, which never happens, and the minute loop stops for good.
func writeControl(path, value string) {
	file, err := unix.Open(path, unix.O_WRONLY|unix.O_CLOEXEC, 0)
	if err != nil {
		return
	}
	unix.Write(file, []byte(value))
	unix.Close(file)
}

// /proc/meminfo, in bytes; the root cgroup's memory.stat counts only what is charged to the root itself.
func memoryInfo() map[string]int64 {
	values := map[string]int64{}
	file, err := os.Open("/proc/meminfo")
	if err != nil {
		return values
	}
	defer file.Close()
	lines := bufio.NewScanner(file)
	for lines.Scan() {
		fields := strings.Fields(lines.Text())
		if len(fields) >= 2 {
			kib, _ := strconv.ParseInt(fields[1], 10, 64)
			values[strings.TrimSuffix(fields[0], ":")] = kib << 10
		}
	}
	return values
}

// Free memory in blocks too small to hand back, from /proc/buddyinfo's count of free blocks per order.
func scatteredFreeBytes() int64 {
	file, err := os.Open("/proc/buddyinfo")
	if err != nil {
		return 0
	}
	defer file.Close()
	var bytes int64
	lines := bufio.NewScanner(file)
	for lines.Scan() {
		fields := strings.Fields(lines.Text())
		if len(fields) < 4 {
			continue
		}
		for order, count := range fields[4:] {
			if order < handBackOrder {
				blocks, _ := strconv.ParseInt(count, 10, 64)
				bytes += blocks << (12 + order)
			}
		}
	}
	return bytes
}
