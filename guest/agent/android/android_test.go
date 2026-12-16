package android

import (
	"bytes"
	"encoding/binary"
	"encoding/json"
	"slices"
	"strconv"
	"strings"
	"testing"
)

func TestBundle(t *testing.T) {
	instance := Instance{Name: "pixel", Slot: 2}
	data, err := json.Marshal(bundle(instance, "/run/tug/android/root", "/usr/bin/tug-agent"))
	if err != nil {
		t.Fatal(err)
	}
	var config struct {
		Process struct {
			Args            []string
			Capabilities    map[string][]string
			NoNewPrivileges bool
		}
		Root struct {
			Path     string
			Readonly bool
		}
		Mounts []struct{ Destination, Type, Source string }
		Linux  struct {
			CgroupsPath string
			Namespaces  []struct{ Type, Path string }
			Seccomp     struct {
				Syscalls []struct {
					Names    []string
					ErrnoRet *int
				}
			}
		}
	}
	if err := json.Unmarshal(data, &config); err != nil {
		t.Fatal(err)
	}
	if !config.Root.Readonly || config.Root.Path != "/run/tug/android/root" {
		t.Errorf("root %+v, want the shared root read-only", config.Root)
	}
	if !slices.Equal(config.Process.Args, []string{MergingInit, "/init"}) {
		t.Errorf("args %v", config.Process.Args)
	}
	if !slices.Contains(config.Process.Capabilities["effective"], "CAP_SYS_RESOURCE") || slices.Contains(config.Process.Capabilities["bounding"], "CAP_SYS_MODULE") {
		t.Errorf("capabilities %v", config.Process.Capabilities["bounding"])
	}
	sources := map[string]string{}
	for _, m := range config.Mounts {
		sources[m.Destination] = m.Source
	}
	wanted := map[string]string{
		"/dev/binder":           "/run/tug/android/slots/slot2/binderfs/binder",
		"/dev/hwbinder":         "/run/tug/android/slots/slot2/binderfs/hwbinder",
		"/dev/vndbinder":        "/run/tug/android/slots/slot2/binderfs/vndbinder",
		"/dev":                  "/run/tug/android/slots/slot2/dev",
		"/data":                 "/var/lib/tug/android/instances/pixel/data",
		"/run/xdg":              "/run/tug/android/slots/slot2/session",
		"/vendor/waydroid.prop": "/run/tug/android/waydroid.prop",
		MergingInit:             "/usr/bin/tug-agent",
	}
	for destination, source := range wanted {
		if sources[destination] != source {
			t.Errorf("%s from %q, want %q", destination, sources[destination], source)
		}
	}
	if !slices.Contains(config.Linux.Namespaces, struct{ Type, Path string }{"network", "/run/netns/android-slot2"}) {
		t.Errorf("namespaces %v, want the instance's network", config.Linux.Namespaces)
	}
	if slices.ContainsFunc(config.Linux.Namespaces, func(n struct{ Type, Path string }) bool { return n.Type == "user" }) {
		t.Error("Android needs real root in the VM, as under Waydroid's LXC")
	}
	blocked := map[string]int{}
	for _, rule := range config.Linux.Seccomp.Syscalls {
		for _, name := range rule.Names {
			blocked[name] = *rule.ErrnoRet
		}
	}
	if code, found := blocked["reboot"]; !found || code == 0 {
		t.Errorf("reboot answers %d, want a refusal", code)
	}
	if code, found := blocked["settimeofday"]; !found || code != 0 {
		t.Errorf("settimeofday: found %v, answers %d, want a silent success", found, code)
	}
}

func TestProps(t *testing.T) {
	got := props(baseProps, strings.Split("# comment\nro.debuggable=0\npersist.waydroid.width=540\n\n", "\n"))
	lines := strings.Split(strings.TrimSpace(got), "\n")
	if !slices.Contains(lines, "ro.debuggable=0") || slices.Contains(lines, "ro.debuggable=1") {
		t.Errorf("a later layer does not win:\n%s", got)
	}
	if lines[len(lines)-1] != "persist.waydroid.width=540" || strings.Contains(got, "#") {
		t.Errorf("unexpected lines:\n%s", got)
	}
	if !slices.Contains(lines, "waydroid.wayland_display=wayland-0") || !slices.Contains(lines, "waydroid.xdg_runtime_dir=/run/xdg") {
		t.Errorf("no session socket:\n%s", got)
	}
}

func TestSlotsAndAddresses(t *testing.T) {
	cases := []struct {
		taken []int
		want  int
	}{{nil, 0}, {[]int{0, 1}, 2}, {[]int{0, 2}, 1}, {[]int{1}, 0}}
	for _, c := range cases {
		var instances []Instance
		for _, slot := range c.taken {
			instances = append(instances, Instance{Slot: slot})
		}
		if got := freeSlot(instances); got != c.want {
			t.Errorf("slots %v taken: got %d, want %d", c.taken, got, c.want)
		}
	}
	second := Instance{Name: "b", Slot: 1}
	if second.AdbPort() != 15566 || second.address() != "192.168.240.3" {
		t.Errorf("slot 1: port %d, address %s", second.AdbPort(), second.address())
	}
}

// Read back the way Java's DataInputStream does in IpConfigStore.readIpConfigurations.
func TestIpConfig(t *testing.T) {
	in := bytes.NewReader(ipConfig("192.168.240.2", "192.168.240.1", "192.168.234.1"))
	number := func() int32 { var v int32; binary.Read(in, binary.BigEndian, &v); return v }
	text := func() string {
		var length uint16
		binary.Read(in, binary.BigEndian, &length)
		value := make([]byte, length)
		in.Read(value)
		return string(value)
	}
	if version := number(); version != 3 {
		t.Fatalf("version %d", version)
	}
	got := map[string]string{}
	for key := text(); key != "eos" && key != ""; key = text() {
		switch key {
		case "linkAddress":
			got[key] = text()
			got["prefix"] = strconv.Itoa(int(number()))
		case "gateway":
			number()
			number()
			got[key] = text()
		default:
			got[key] = text()
		}
	}
	want := map[string]string{"ipAssignment": "STATIC", "linkAddress": "192.168.240.2", "gateway": "192.168.240.1",
		"prefix": "24", "dns": "192.168.234.1", "proxySettings": "NONE", "id": "eth0"}
	for key, value := range want {
		if got[key] != value {
			t.Errorf("%s = %q, want %q", key, got[key], value)
		}
	}
}

func TestPushResultReadsTheStubsAnswer(t *testing.T) {
	sent, err := pushResult("Broadcasting: Intent { flg=0x400000 cmp=com.google.android.gms/dev.tug.gms.PushReceiver (has extras) }\r\nBroadcast completed: result=0, data=\"sent to dev.tug.gmstest\"\r\n", nil)
	if err != nil || sent != "sent to dev.tug.gmstest" {
		t.Fatalf("delivered push: %q, %v", sent, err)
	}
	_, err = pushResult("Broadcast completed: result=1, data=\"dev.tug.gmstest is force-stopped; open it once, then push again\"\n", nil)
	if err == nil || err.Error() != "push not sent: dev.tug.gmstest is force-stopped; open it once, then push again" {
		t.Fatalf("refused push: %v", err)
	}
	if _, err = pushResult("Error: Bad component name", nil); err == nil {
		t.Fatal("output without a broadcast result must fail")
	}
}
