package main

import (
	"bufio"
	"encoding/json"
	"fmt"
	"slices"
	"strings"
	"time"

	"tug/hostchange"
	"tug/vsock"
)

// Reports the running container count, for idle stop, and the Mac folders they bind mount, for file events.
func watchRunning(host vsock.Conn) {
	for {
		events, err := dockerAPI.Get(`http://docker/events?filters={"type":["container"],"event":["start","die"]}`)
		if err != nil {
			time.Sleep(50 * time.Millisecond)
			continue
		}
		count, folders := -1, ""
		lines := bufio.NewScanner(events.Body)
		for {
			if containers, err := running(""); err == nil {
				if len(containers) != count {
					count = len(containers)
					if _, err := fmt.Fprintf(host, "running %d\n", count); err != nil {
						events.Body.Close()
						return
					}
				}
				if bound := boundFolders(containers); bound != folders {
					folders = bound
					if _, err := fmt.Fprintf(host, "folders %s\n", folders); err != nil {
						events.Body.Close()
						return
					}
				}
			}
			if !lines.Scan() {
				break
			}
		}
		events.Body.Close()
	}
}

func boundFolders(containers []container) string {
	sources := []string{}
	for _, found := range containers {
		for _, mount := range found.Mounts {
			if mount.Type == "bind" && strings.HasPrefix(mount.Source, hostchange.Share+"/") {
				sources = append(sources, mount.Source)
			}
		}
	}
	slices.Sort(sources)
	encoded, _ := json.Marshal(slices.Compact(sources))
	return string(encoded)
}
