package main

import (
	"bufio"
	"os"
	"strconv"
	"strings"
	"time"
)

// The cache only shrinks under memory pressure, which a mostly empty guest never feels, so it would hold Mac memory.
func returnColdCache() {
	for range time.Tick(time.Minute) {
		if cold := inactiveFileBytes(); cold > 64<<20 {
			os.WriteFile("/sys/fs/cgroup/memory.reclaim", []byte(strconv.FormatInt(cold, 10)), 0)
		}
	}
}

func inactiveFileBytes() int64 {
	file, err := os.Open("/sys/fs/cgroup/memory.stat")
	if err != nil {
		return 0
	}
	defer file.Close()
	lines := bufio.NewScanner(file)
	for lines.Scan() {
		if value, found := strings.CutPrefix(lines.Text(), "inactive_file "); found {
			bytes, _ := strconv.ParseInt(value, 10, 64)
			return bytes
		}
	}
	return 0
}
