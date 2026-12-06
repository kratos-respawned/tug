package main

import (
	"bufio"
	"os"
	"strconv"
	"strings"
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
// Mac caches the same files itself. During work only the cold part goes; once the disk is quiet, all of
// it that no process maps. Freed memory lies in pieces between pages still in use, which compaction
// moves together; it runs again only when compactionGrowth more has scattered than the last run in a
// quiet minute left behind, because a run during work cannot move what the work holds.
func returnFreeMemory(quiet bool, settled int64) int64 {
	memory := memoryInfo()
	unused := memory["Inactive(file)"]
	if quiet {
		unused = memory["Active(file)"] + memory["Inactive(file)"] - mappedFiles(memory)
	}
	if unused > smallestReclaim {
		os.WriteFile("/sys/fs/cgroup/memory.reclaim", []byte(strconv.FormatInt(unused, 10)), 0)
	}
	scattered := scatteredFreeBytes()
	if scattered > settled+compactionGrowth {
		os.WriteFile("/proc/sys/vm/compact_memory", []byte("1"), 0)
		if quiet {
			return scatteredFreeBytes()
		}
		return settled
	}
	return min(settled, scattered)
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
