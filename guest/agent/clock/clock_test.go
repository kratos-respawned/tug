package clock

import (
	"testing"
	"time"
)

func TestOffset(t *testing.T) {
	now := time.Date(2026, 12, 4, 12, 0, 0, 500_000_000, time.UTC)
	cases := []struct {
		value string
		want  int64
	}{
		{"-30d", -30 * 86400},
		{"+2h", 7200},
		{"+90m", 5400},
		{"+45s", 45},
		{"+0s", 0},
		{"+365d", 365 * 86400},
		{"2026-12-04T13:00:00", 3600},
		{"2026-12-04T13:00:00Z", 3600},
		{"2026-12-04T13:00:00+05:30", 3600 - 5*3600 - 30*60},
		{"2026-01-01T09:00:00", time.Date(2026, 1, 1, 9, 0, 0, 0, time.UTC).Unix() - now.Unix()},
	}
	for _, c := range cases {
		got, err := Offset(c.value, now)
		if err != nil || got != c.want {
			t.Errorf("Offset(%q) = %d, %v; want %d", c.value, got, err, c.want)
		}
	}
}

func TestOffsetRejectsBadInput(t *testing.T) {
	for _, value := range []string{"", "+", "-d", "30d", "+30", "+30w", "+-5d", "++5d", "+5 d", "+1.5h",
		"+99999999999999999999d", "+200000000000000d", "2026-13-01T00:00:00", "2026-01-01", "yesterday", "reset"} {
		if got, err := Offset(value, time.Now()); err == nil {
			t.Errorf("Offset(%q) = %d, want an error", value, got)
		}
	}
}
