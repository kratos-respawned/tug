package main

import (
	"testing"
	"time"
)

func TestKeepingAwake(t *testing.T) {
	now := time.Date(2026, 12, 7, 12, 0, 0, 0, time.UTC)
	started := func(ago time.Duration, restarts int, restarting bool) container {
		var found container
		found.State.Running = true
		found.State.Restarting = restarting
		found.State.StartedAt = now.Add(-ago)
		found.RestartCount = restarts
		return found
	}
	cases := []struct {
		name       string
		containers []container
		count      int
		wait       time.Duration
	}{
		{"started by hand a moment ago", []container{started(time.Second, 0, false)}, 1, 0},
		{"crash loop waiting for its next restart", []container{started(time.Minute, 7, true)}, 0, 0},
		{"crash loop just restarted", []container{started(2*time.Second, 7, false)}, 0, 8 * time.Second},
		{"restarted once and stayed up", []container{started(11*time.Second, 1, false)}, 1, 0},
		{"a crash loop next to a database", []container{
			started(3*time.Second, 4, false),
			started(time.Hour, 0, false),
			started(6*time.Second, 1, false),
		}, 1, 4 * time.Second},
	}
	for _, c := range cases {
		count, wait := keepingAwake(c.containers, now)
		if count != c.count || wait != c.wait {
			t.Errorf("%s: %d containers, next check in %v; want %d, %v", c.name, count, wait, c.count, c.wait)
		}
	}
}
