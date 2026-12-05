package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strconv"
	"strings"
)

// dockerd binds a port to 0.0.0.0 and :: both when -p names those addresses and when it names none.
// On the Mac a port with no address opens on loopback only, unless tugd boots the VM with tug.ports=all.
func macAddress(transport, address, port string) string {
	if address != "0.0.0.0" && address != "::" || portsOnAllAddresses() || askedFor(transport, address, port) {
		return address
	}
	if address == "::" {
		return "::1"
	}
	return "127.0.0.1"
}

func portsOnAllAddresses() bool {
	commandLine, _ := os.ReadFile("/proc/cmdline")
	return strings.Contains(" "+string(commandLine)+" ", " tug.ports=all ")
}

// From dockerd's own files, because asking dockerd would wait for the container start that runs this.
func askedFor(transport, address, port string) bool {
	number, _ := strconv.Atoi(port)
	files, _ := filepath.Glob("/var/lib/docker/containers/*/hostconfig.json")
	for _, file := range files {
		data, err := os.ReadFile(file)
		if err != nil {
			continue
		}
		var config struct {
			PortBindings map[string][]struct{ HostIp, HostPort string }
		}
		if json.Unmarshal(data, &config) != nil {
			continue
		}
		for container, bindings := range config.PortBindings {
			if !strings.HasSuffix(container, "/"+transport) {
				continue
			}
			for _, binding := range bindings {
				if binding.HostIp == address && inRange(binding.HostPort, number) {
					return true
				}
			}
		}
	}
	return false
}

func inRange(ports string, port int) bool {
	first, last, isRange := strings.Cut(ports, "-")
	low, err := strconv.Atoi(first)
	if err != nil {
		return false
	}
	high := low
	if isRange {
		high, _ = strconv.Atoi(last)
	}
	return low <= port && port <= high
}
