package main

import (
	"encoding/json"
	"testing"
)

func TestGUIContainersGetRoomInDevShmUnlessTheyChoseASize(t *testing.T) {
	for _, test := range []struct{ given, want string }{
		{"size=67108864", "size=1073741824"},
		{"size=134217728", "size=134217728"},
		{"size=16777216", "size=16777216"},
	} {
		var config map[string]any
		bundle := `{"mounts":[{"destination":"/dev/shm","type":"tmpfs","source":"shm",` +
			`"options":["nosuid","noexec","nodev","mode=1777","` + test.given + `"]}]}`
		if err := json.Unmarshal([]byte(bundle), &config); err != nil {
			t.Fatal(err)
		}
		if err := growShm(config); err != nil {
			t.Fatal(err)
		}
		options := config["mounts"].([]any)[0].(map[string]any)["options"].([]any)
		if got := options[4]; got != test.want || options[3] != "mode=1777" {
			t.Errorf("%s: got %v", test.given, options)
		}
	}
}
