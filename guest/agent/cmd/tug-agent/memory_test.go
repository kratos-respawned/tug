package main

import "testing"

func TestCompactionFloor(t *testing.T) {
	const mib = 1 << 20
	cases := []struct {
		name                 string
		floor, before, after int64
		allQuiet             bool
		want                 int64
	}{
		{"a run while Android boots moves little; the next minute tries again", 0, 600 * mib, 580 * mib, false, 0},
		{"a run during work keeps the floor a quiet minute set", 48 * mib, 600 * mib, 400 * mib, false, 48 * mib},
		{"a quiet run that could not move anything waits for more", 0, 100 * mib, 98 * mib, true, 98 * mib},
		{"a quiet run that helped lets the next minute run again", 300 * mib, 400 * mib, 60 * mib, true, 0},
	}
	for _, c := range cases {
		if got := floorAfterCompaction(c.floor, c.before, c.after, c.allQuiet); got != c.want {
			t.Errorf("%s: floor %d MiB, want %d MiB", c.name, got/mib, c.want/mib)
		}
	}
}
