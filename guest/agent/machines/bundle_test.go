package machines

import (
	"encoding/json"
	"slices"
	"strings"
	"testing"

	"tug/x86"
)

type runcConfig struct {
	Process struct {
		Args         []string
		Capabilities map[string][]string
	}
	Mounts []struct {
		Destination, Type, Source string
		Options                   []string
	}
	Linux struct {
		UIDMappings []struct{ ContainerID, HostID, Size int }
		GIDMappings []struct{ ContainerID, HostID, Size int }
		CgroupsPath string
		Namespaces  []struct{ Type, Path string }
		TimeOffsets map[string]struct{ Secs int64 }
		Resources   struct {
			Devices []struct {
				Allow  bool
				Access string
			}
		}
	}
}

func TestBundle(t *testing.T) {
	cases := []struct {
		name       string
		machine    Machine
		offset     int64
		translator string
		qemu       bool
	}{
		{"arm64", Machine{Name: "m1", Arch: "arm64"}, 0, x86.FEX, false},
		{"amd64 under FEX", Machine{Name: "m2", Arch: "amd64"}, 0, x86.FEX, false},
		{"amd64 handed to QEMU", Machine{Name: "m3", Arch: "amd64"}, 0, x86.QEMU, true},
		{"30 days back", Machine{Name: "m4", Arch: "arm64", Clock: "-30d"}, -30 * 86400, x86.FEX, false},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			data, err := json.Marshal(bundle(c.machine, c.offset, c.translator))
			if err != nil {
				t.Fatal(err)
			}
			var config runcConfig
			if err := json.Unmarshal(data, &config); err != nil {
				t.Fatal(err)
			}

			var namespaces []string
			for _, namespace := range config.Linux.Namespaces {
				if namespace.Path != "" {
					t.Errorf("joins namespace %s at %s", namespace.Type, namespace.Path)
				}
				namespaces = append(namespaces, namespace.Type)
			}
			slices.Sort(namespaces)
			if want := []string{"cgroup", "ipc", "mount", "pid", "time", "user", "uts"}; !slices.Equal(namespaces, want) {
				t.Errorf("namespaces %v, want %v: the VM's network and nothing else shared", namespaces, want)
			}
			for _, mappings := range [][]struct{ ContainerID, HostID, Size int }{config.Linux.UIDMappings, config.Linux.GIDMappings} {
				if len(mappings) != 1 || mappings[0].ContainerID != 0 || mappings[0].HostID == 0 || mappings[0].Size != 65536 {
					t.Errorf("id mappings %v: machine root must be an unprivileged id in the VM", mappings)
				}
			}
			if config.Linux.CgroupsPath != "/machines/"+c.machine.Name {
				t.Errorf("cgroup %s", config.Linux.CgroupsPath)
			}
			if got := config.Linux.TimeOffsets["realtime"].Secs; got != c.offset {
				t.Errorf("realtime offset %d, want %d", got, c.offset)
			}

			for _, set := range []string{"bounding", "effective", "permitted"} {
				granted := config.Process.Capabilities[set]
				if !slices.Contains(granted, "CAP_SYS_ADMIN") {
					t.Errorf("%s lacks CAP_SYS_ADMIN, which systemd needs for its mounts", set)
				}
				for _, refused := range []string{"CAP_NET_ADMIN", "CAP_SYS_MODULE", "CAP_SYS_TIME", "CAP_SYS_BOOT", "CAP_SYS_RAWIO", "CAP_BPF"} {
					if slices.Contains(granted, refused) {
						t.Errorf("%s grants %s", set, refused)
					}
				}
			}
			if devices := config.Linux.Resources.Devices; len(devices) == 0 || devices[0].Allow || devices[0].Access != "rwm" {
				t.Errorf("device rules %v do not start by denying every device", devices)
			}

			mounts := map[string]string{}
			for _, mount := range config.Mounts {
				mounts[mount.Destination] = mount.Type + " " + mount.Source + " " + strings.Join(mount.Options, ",")
			}
			want := map[string]string{
				"/Users":           "bind /Users rbind",
				"/etc/resolv.conf": "bind /etc/resolv.conf bind,ro",
				"/etc/hosts":       "bind " + home + "/" + c.machine.Name + "/hosts bind",
				"/sys":             "bind /sys rbind,rro,nosuid,noexec,nodev",
				"/sys/fs/cgroup":   "cgroup cgroup nosuid,noexec,nodev,relatime,rw",
			}
			for destination, mount := range want {
				if mounts[destination] != mount {
					t.Errorf("%s mounted as %q, want %q", destination, mounts[destination], mount)
				}
			}
			if _, hasQEMU := mounts[x86.QEMUInContainer]; hasQEMU != c.qemu {
				t.Errorf("QEMU mounted: %v, want %v", hasQEMU, c.qemu)
			}
			if config.Process.Args[0] != "/sbin/init" {
				t.Errorf("runs %v", config.Process.Args)
			}
		})
	}
}
