package main

import (
	"bytes"
	"os"
	"strings"
)

// Docker Desktop and OrbStack resolve these names to the Mac in every container; the Mac's end of the
// VM network is the gateway the VM booted with. dockerd rewrites the hosts file when it connects the
// container's network, after create, so the names go in at start.
func addMacNames(container string) {
	gateway := bootParameter("tug.gateway")
	hostsFile := "/var/lib/docker/containers/" + container + "/hosts"
	hosts, err := os.ReadFile(hostsFile)
	if gateway == "" || err != nil || bytes.Contains(hosts, []byte("host.docker.internal")) {
		return
	}
	file, err := os.OpenFile(hostsFile, os.O_APPEND|os.O_WRONLY, 0)
	if err != nil {
		return
	}
	defer file.Close()
	file.WriteString(gateway + "\thost.docker.internal gateway.docker.internal\n")
}

func bootParameter(name string) string {
	commandLine, _ := os.ReadFile("/proc/cmdline")
	for _, word := range strings.Fields(string(commandLine)) {
		if value, found := strings.CutPrefix(word, name+"="); found {
			return value
		}
	}
	return ""
}
