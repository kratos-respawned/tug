package machines

import (
	"encoding/json"
	"os"
	"path/filepath"

	"tug/gui"
	"tug/x86"
)

type spec struct {
	OCIVersion string  `json:"ociVersion"`
	Process    process `json:"process"`
	Root       struct {
		Path string `json:"path"`
	} `json:"root"`
	Hostname string  `json:"hostname"`
	Mounts   []mount `json:"mounts"`
	Linux    linux   `json:"linux"`
}

type process struct {
	Terminal     bool         `json:"terminal,omitempty"`
	User         user         `json:"user"`
	Args         []string     `json:"args"`
	Env          []string     `json:"env"`
	Cwd          string       `json:"cwd"`
	Capabilities capabilities `json:"capabilities"`
}

type user struct {
	UID            int   `json:"uid"`
	GID            int   `json:"gid"`
	AdditionalGids []int `json:"additionalGids,omitempty"`
}

type capabilities struct {
	Bounding  []string `json:"bounding"`
	Effective []string `json:"effective"`
	Permitted []string `json:"permitted"`
}

type mount struct {
	Destination string   `json:"destination"`
	Type        string   `json:"type"`
	Source      string   `json:"source"`
	Options     []string `json:"options,omitempty"`
}

type linux struct {
	UIDMappings   []idMapping           `json:"uidMappings"`
	GIDMappings   []idMapping           `json:"gidMappings"`
	CgroupsPath   string                `json:"cgroupsPath"`
	Namespaces    []namespace           `json:"namespaces"`
	TimeOffsets   map[string]timeOffset `json:"timeOffsets,omitempty"`
	Resources     resources             `json:"resources"`
	MaskedPaths   []string              `json:"maskedPaths"`
	ReadonlyPaths []string              `json:"readonlyPaths"`
}

type idMapping struct {
	ContainerID int `json:"containerID"`
	HostID      int `json:"hostID"`
	Size        int `json:"size"`
}

type namespace struct {
	Type string `json:"type"`
}

type timeOffset struct {
	Secs     int64 `json:"secs"`
	Nanosecs int   `json:"nanosecs"`
}

type resources struct {
	Devices []deviceRule `json:"devices"`
}

type deviceRule struct {
	Allow  bool   `json:"allow"`
	Access string `json:"access"`
}

// systemd-nspawn's set without the ones that change the VM's network, kernel or clock, or kexec another kernel.
var machineCapabilities = []string{
	"CAP_AUDIT_CONTROL", "CAP_AUDIT_WRITE", "CAP_CHOWN", "CAP_DAC_OVERRIDE", "CAP_DAC_READ_SEARCH", "CAP_FOWNER",
	"CAP_FSETID", "CAP_IPC_LOCK", "CAP_IPC_OWNER", "CAP_KILL", "CAP_LEASE", "CAP_LINUX_IMMUTABLE", "CAP_MKNOD",
	"CAP_NET_BIND_SERVICE", "CAP_NET_BROADCAST", "CAP_NET_RAW", "CAP_SETFCAP", "CAP_SETGID", "CAP_SETPCAP",
	"CAP_SETUID", "CAP_SYS_ADMIN", "CAP_SYS_CHROOT", "CAP_SYS_NICE", "CAP_SYS_PTRACE", "CAP_SYS_RESOURCE",
	"CAP_SYS_TTY_CONFIG",
}

// Root in a machine is this unprivileged id in the VM, so files that act on the whole VM, such as
// kernel.core_pattern in /proc/sys, stay out of its reach even when it mounts its own proc.
const (
	firstID = 1 << 20
	idCount = 1 << 16
)

const searchPath = "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

// No network namespace: the machine is on the VM's network, like a WSL distro.
func bundle(m Machine, offsetSeconds int64, translator string) spec {
	var s spec
	s.OCIVersion = "1.2.0"
	s.Process = process{
		Args:         []string{"/sbin/init"},
		Env:          []string{searchPath, "container=tug"},
		Cwd:          "/",
		Capabilities: capabilities{Bounding: machineCapabilities, Effective: machineCapabilities, Permitted: machineCapabilities},
	}
	s.Root.Path = filepath.Join(directory(m.Name), "rootfs")
	s.Hostname = m.Name
	s.Mounts = []mount{
		{"/proc", "proc", "proc", nil},
		{"/dev", "tmpfs", "tmpfs", []string{"nosuid", "strictatime", "mode=755", "size=65536k"}},
		{"/dev/pts", "devpts", "devpts", []string{"nosuid", "noexec", "newinstance", "ptmxmode=0666", "mode=0620", "gid=5"}},
		{"/dev/shm", "tmpfs", "shm", []string{"nosuid", "noexec", "nodev", "mode=1777"}},
		{"/dev/mqueue", "mqueue", "mqueue", []string{"nosuid", "noexec", "nodev"}},
		// The VM's, since only a user namespace that owns the network may mount sysfs.
		{"/sys", "bind", "/sys", []string{"rbind", "rro", "nosuid", "noexec", "nodev"}},
		{"/sys/fs/cgroup", "cgroup", "cgroup", []string{"nosuid", "noexec", "nodev", "relatime", "rw"}},
		{"/run", "tmpfs", "tmpfs", []string{"nosuid", "nodev", "mode=755"}},
		// systemd leaves a /tmp that is already mounted alone, so the X11 sockets bound into it stay.
		{"/tmp", "tmpfs", "tmpfs", []string{"nosuid", "nodev", "mode=1777"}},
		{gui.Inside, "bind", gui.MachineScope(m.Name), []string{"rbind"}},
		{gui.InsideX11, "bind", gui.MachineX11(m.Name), []string{"rbind"}},
		{gui.SoundFolder, "bind", gui.SoundSockets, []string{"rbind"}},
		{"/Users", "bind", "/Users", []string{"rbind"}},
		{"/etc/hosts", "bind", filepath.Join(directory(m.Name), "hosts"), []string{"bind"}},
		{"/etc/resolv.conf", "bind", "/etc/resolv.conf", []string{"bind", "ro"}},
	}
	// FEX hands what it cannot run to the QEMU at this path; without FEX, binfmt_misc points at QEMU itself.
	if m.Arch == "amd64" && translator == x86.QEMU && x86.FEXWorks() {
		s.Mounts = append(s.Mounts, mount{x86.QEMUInContainer, "bind", x86.QEMUInVM, []string{"bind", "ro", "nosuid"}})
	}
	ids := []idMapping{{ContainerID: 0, HostID: firstID, Size: idCount}}
	s.Linux = linux{
		UIDMappings: ids,
		GIDMappings: ids,
		CgroupsPath: gui.MachineCgroup(m.Name),
		Namespaces:  []namespace{{"user"}, {"pid"}, {"ipc"}, {"uts"}, {"mount"}, {"cgroup"}, {"time"}},
		// runc adds /dev/null, /dev/zero, the ttys and the like after this; no disk of the VM is reachable.
		Resources: resources{Devices: []deviceRule{{Allow: false, Access: "rwm"}}},
		MaskedPaths: []string{"/proc/acpi", "/proc/asound", "/proc/kcore", "/proc/keys", "/proc/latency_stats", "/proc/timer_list",
			"/proc/timer_stats", "/proc/sched_debug", "/proc/scsi", "/sys/firmware", "/sys/devices/virtual/powercap"},
		ReadonlyPaths: []string{"/proc/bus", "/proc/fs", "/proc/irq", "/proc/sys", "/proc/sysrq-trigger"},
	}
	if offsetSeconds != 0 {
		s.Linux.TimeOffsets = map[string]timeOffset{"realtime": {Secs: offsetSeconds}}
	}
	return s
}

func writeJSON(path string, value any) error {
	data, err := json.Marshal(value)
	if err != nil {
		return err
	}
	return os.WriteFile(path, data, 0o600)
}
