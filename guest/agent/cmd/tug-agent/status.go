package main

import (
	"bufio"
	"encoding/json"
	"os"
	"strconv"
	"strings"

	"tug/clock"
	"tug/x86"
)

type containerStatus struct {
	Name          string `json:"name"`
	Image         string `json:"image"`
	Label         string `json:"label,omitempty"`
	OffsetSeconds int64  `json:"offsetSeconds"`
	Translator    string `json:"translator,omitempty"`
}

func status() (string, error) {
	containers, err := running("")
	if err != nil {
		return "", err
	}
	report := struct {
		MemoryTotal     int64             `json:"memoryTotal"`
		MemoryAvailable int64             `json:"memoryAvailable"`
		Translator      string            `json:"translator"`
		Containers      []containerStatus `json:"containers"`
	}{Containers: []containerStatus{}}
	report.MemoryTotal, report.MemoryAvailable = memory()
	translator, _ := os.ReadFile("/run/tug/translator")
	report.Translator = strings.TrimSpace(string(translator))
	for _, found := range containers {
		entry := containerStatus{Name: found.Name, Image: found.Config.Image, Label: found.Config.Labels[clock.Label]}
		entry.OffsetSeconds, _ = clock.Current(found.State.Pid)
		if translator, _ := x86.For(found.Config.Labels); translator != x86.Default() {
			entry.Translator = translator
		}
		report.Containers = append(report.Containers, entry)
	}
	data, err := json.Marshal(report)
	return string(data), err
}

func memory() (total, available int64) {
	file, err := os.Open("/proc/meminfo")
	if err != nil {
		return 0, 0
	}
	defer file.Close()
	lines := bufio.NewScanner(file)
	for lines.Scan() {
		fields := strings.Fields(lines.Text())
		if len(fields) < 2 {
			continue
		}
		kib, _ := strconv.ParseInt(fields[1], 10, 64)
		switch fields[0] {
		case "MemTotal:":
			total = kib << 10
		case "MemAvailable:":
			available = kib << 10
		}
	}
	return total, available
}
