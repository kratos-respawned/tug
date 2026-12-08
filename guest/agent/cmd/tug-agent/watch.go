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

// Docker resets a container's restart back-off once it has run this long, so a container its restart policy
// brought back counts only after that: one that crashes in a loop never keeps the VM up.
const settleTime = 10 * time.Second

// Reports the count of containers that keep the VM up, for idle stop, and the Mac folders running ones bind
// mount, for file events.
func watchRunning(host vsock.Conn) {
	for {
		events, err := dockerAPI.Get(`http://docker/events?filters={"type":["container"],"event":["start","die"]}`)
		if err != nil {
			time.Sleep(50 * time.Millisecond)
			continue
		}
		changed := make(chan struct{}, 1)
		go func() {
			lines := bufio.NewScanner(events.Body)
			for lines.Scan() {
				select {
				case changed <- struct{}{}:
				default:
				}
			}
			close(changed)
		}()
		err = reportRunning(host, changed)
		events.Body.Close()
		if err != nil {
			return
		}
	}
}

func reportRunning(host vsock.Conn, changed <-chan struct{}) error {
	count, folders := -1, ""
	var recheck <-chan time.Time
	for {
		if containers, err := running(""); err == nil {
			staying, wait := keepingAwake(containers, time.Now())
			if staying != count {
				count = staying
				if _, err := fmt.Fprintf(host, "running %d\n", count); err != nil {
					return err
				}
			}
			if bound := boundFolders(containers); bound != folders {
				folders = bound
				if _, err := fmt.Fprintf(host, "folders %s\n", folders); err != nil {
					return err
				}
			}
			recheck = nil
			if wait > 0 {
				recheck = time.After(wait)
			}
		}
		select {
		case _, open := <-changed:
			if !open {
				return nil
			}
		case <-recheck:
		}
	}
}

// How many containers keep the VM up, and how long until one that is still settling would count.
func keepingAwake(containers []container, now time.Time) (int, time.Duration) {
	count, wait := 0, time.Duration(0)
	for _, found := range containers {
		if found.State.Restarting {
			continue
		}
		left := settleTime - now.Sub(found.State.StartedAt)
		if found.RestartCount == 0 || left <= 0 {
			count++
		} else if wait == 0 || left < wait {
			wait = left
		}
	}
	return count, wait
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
