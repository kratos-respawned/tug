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
// goes. Freed memory lies in pieces between pages still in use, which compaction moves together; it runs
// again only when compactionGrowth more has scattered than the last run in a quiet minute left behind,
// because a run during work cannot move what the work holds.
func returnFreeMemory(diskQuiet, bindsQuiet bool, settled int64) int64 {
	quiet := diskQuiet && bindsQuiet
	memory := memoryInfo()
	var unused int64
	if quiet {
		unused = memory["Active(file)"] + memory["Inactive(file)"] - mappedFiles(memory)
	} else if bindsQuiet {
		unused = memory["Inactive(file)"]
	}
	if unused > smallestReclaim {
		writeControl("/sys/fs/cgroup/memory.reclaim", strconv.FormatInt(unused, 10))
	}
	scattered := scatteredFreeBytes()
	if scattered > settled+compactionGrowth {
		writeControl("/proc/sys/vm/compact_memory", "1")
		if quiet {
			return scatteredFreeBytes()
		}
		return settled
	}
	return min(settled, scattered)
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

// Mapped counts shared memory too, which is not page cache.
func mappedFiles(memory map[string]int64) int64 {
	return max(memory["Mapped"]-memory["Shmem"], 0)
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
