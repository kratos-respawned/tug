package clock

import (
	"bufio"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"strconv"
	"strings"
	"time"
)

const (
	Label = "tug.clock"
	// A container with this label shares the VM's clock and cannot be moved, for programs that must.
	None = "none"
)

var units = map[byte]int64{'s': 1, 'm': 60, 'h': 3600, 'd': 86400}

func Offset(value string, now time.Time) (int64, error) {
	if value != "" && (value[0] == '+' || value[0] == '-') {
		return relative(value)
	}
	for _, layout := range []string{time.RFC3339, "2006-01-02T15:04:05"} {
		if moment, err := time.Parse(layout, value); err == nil {
			return moment.Unix() - now.Unix(), nil
		}
	}
	return 0, fmt.Errorf("%q is not a time: use an offset like -30d, +2h, +90m, +45s or a time like 2026-01-01T09:00:00", value)
}

func relative(value string) (int64, error) {
	invalid := fmt.Errorf("%q is not an offset: use + or - and a whole number of s, m, h or d, like -30d", value)
	if len(value) < 3 {
		return 0, invalid
	}
	digits := value[1 : len(value)-1]
	unit, known := units[value[len(value)-1]]
	if !known || strings.Trim(digits, "0123456789") != "" {
		return 0, invalid
	}
	count, err := strconv.ParseInt(digits, 10, 64)
	if err != nil || count > (1<<62)/unit {
		return 0, invalid
	}
	if value[0] == '-' {
		return -count * unit, nil
	}
	return count * unit, nil
}

// From dockerd's own file, because dockerd does not pass labels to the OCI runtime.
func ContainerLabel(id string) (string, error) {
	data, err := os.ReadFile("/var/lib/docker/containers/" + id + "/config.v2.json")
	if errors.Is(err, os.ErrNotExist) {
		return "", nil
	}
	if err != nil {
		return "", err
	}
	var container struct {
		Config struct{ Labels map[string]string }
	}
	if err := json.Unmarshal(data, &container); err != nil {
		return "", err
	}
	return container.Config.Labels[Label], nil
}

func Set(pid int, seconds int64) error {
	line := fmt.Sprintf("realtime %d 0\n", seconds)
	return os.WriteFile(fmt.Sprintf("/proc/%d/timens_offsets", pid), []byte(line), 0)
}

// Own reports whether a process has a time namespace of its own rather than the VM's.
func Own(pid int) bool {
	mine, err := os.Readlink(fmt.Sprintf("/proc/%d/ns/time", pid))
	vm, _ := os.Readlink("/proc/1/ns/time")
	return err == nil && mine != vm
}

func Current(pid int) (int64, error) {
	file, err := os.Open(fmt.Sprintf("/proc/%d/timens_offsets", pid))
	if err != nil {
		return 0, err
	}
	defer file.Close()
	lines := bufio.NewScanner(file)
	for lines.Scan() {
		fields := strings.Fields(lines.Text())
		if len(fields) == 3 && fields[0] == "realtime" {
			return strconv.ParseInt(fields[1], 10, 64)
		}
	}
	return 0, lines.Err()
}
