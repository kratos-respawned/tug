package android

import (
	"path/filepath"

	"tug/gui"
)

type spec struct {
	OCIVersion string  `json:"ociVersion"`
	Process    process `json:"process"`
	Root       root    `json:"root"`
	Hostname   string  `json:"hostname"`
	Mounts     []mount `json:"mounts"`
	Linux      linux   `json:"linux"`
}

type process struct {
	Args            []string     `json:"args"`
	Env             []string     `json:"env"`
	Cwd             string       `json:"cwd"`
	Capabilities    capabilities `json:"capabilities"`
	NoNewPrivileges bool         `json:"noNewPrivileges"`
}

type root struct {
	Path     string `json:"path"`
	Readonly bool   `json:"readonly"`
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
	CgroupsPath string      `json:"cgroupsPath"`
	Namespaces  []namespace `json:"namespaces"`
	Resources   resources   `json:"resources"`
	Seccomp     seccomp     `json:"seccomp"`
}

type namespace struct {
	Type string `json:"type"`
	Path string `json:"path,omitempty"`
}

type resources struct {
	Devices []deviceRule `json:"devices"`
}

type deviceRule struct {
	Allow  bool   `json:"allow"`
	Access string `json:"access"`
}

type seccomp struct {
	DefaultAction string        `json:"defaultAction"`
	Architectures []string      `json:"architectures"`
	Syscalls      []syscallRule `json:"syscalls"`
}

type syscallRule struct {
	Names    []string `json:"names"`
	Action   string   `json:"action"`
	ErrnoRet *uint    `json:"errnoRet,omitempty"`
}

// Waydroid's lxc.cap.keep in config_base.
var androidCapabilities = []string{
	"CAP_AUDIT_CONTROL", "CAP_SYS_NICE", "CAP_WAKE_ALARM", "CAP_SETPCAP", "CAP_SETGID", "CAP_SETUID", "CAP_SYS_PTRACE",
	"CAP_SYS_ADMIN", "CAP_BLOCK_SUSPEND", "CAP_SYS_TIME", "CAP_NET_ADMIN", "CAP_NET_RAW", "CAP_NET_BIND_SERVICE",
	"CAP_KILL", "CAP_DAC_OVERRIDE", "CAP_DAC_READ_SEARCH", "CAP_FSETID", "CAP_MKNOD", "CAP_SYSLOG", "CAP_CHOWN",
	"CAP_SYS_RESOURCE", "CAP_FOWNER", "CAP_IPC_LOCK", "CAP_SYS_CHROOT",
}

func errno(value uint) *uint { return &value }

// Waydroid's waydroid.seccomp: no kernel modules, kexec or reboot; setting the clock or swap succeeds and does
// nothing, so Android never moves the VM's clock, which Docker's containers share.
var androidSeccomp = seccomp{
	DefaultAction: "SCMP_ACT_ALLOW",
	Architectures: []string{"SCMP_ARCH_AARCH64"},
	Syscalls: []syscallRule{
		{[]string{"init_module", "finit_module", "delete_module", "kexec_file_load", "kexec_load", "reboot"}, "SCMP_ACT_ERRNO", errno(1)},
		{[]string{"open_by_handle_at"}, "SCMP_ACT_ERRNO", errno(38)},
		{[]string{"adjtimex", "clock_adjtime", "clock_settime", "settimeofday", "add_key", "keyctl", "request_key",
			"swapoff", "swapon"}, "SCMP_ACT_ERRNO", errno(0)},
	},
}

// The Mac's /Users, read-only. Android's init mounts its own tmpfs on /mnt and /storage after the container starts,
// hiding anything bound there, and a folder in shared storage would have the media scanner index the Mac's home.
const MacFolder = "/mnt_extra/mac"

// Where the agent binds itself into Android, to turn on memory merging before it becomes Android's init.
const MergingInit = "/dev/.tug-init"

// bundle is Waydroid's LXC container as runc sees it, on the shared read-only root.
func bundle(i Instance, androidRoot, agent string) spec {
	var s spec
	s.OCIVersion = "1.2.0"
	s.Process = process{
		Args:            []string{MergingInit, initCommand},
		Env:             []string{"PATH=/system/bin:/system/xbin:/vendor/bin", "container=tug"},
		Cwd:             "/",
		Capabilities:    capabilities{Bounding: androidCapabilities, Effective: androidCapabilities, Permitted: androidCapabilities},
		NoNewPrivileges: true,
	}
	s.Root = root{Path: androidRoot, Readonly: true}
	s.Hostname = i.Name
	run := i.runtimeDir()
	s.Mounts = []mount{
		{"/proc", "proc", "proc", []string{"nosuid", "nodev", "noexec"}},
		{"/sys", "sysfs", "sysfs", []string{"ro", "nosuid", "nodev", "noexec"}},
		{"/sys/fs/cgroup", "cgroup", "cgroup", []string{"nosuid", "nodev", "noexec", "rw"}},
		{"/sys/kernel/debug", "debugfs", "debugfs", nil},
		// A folder of the VM's, so runc leaves it as it is: Android's first stage makes random and urandom itself.
		{"/dev", "bind", filepath.Join(run, "dev"), []string{"rbind"}},
		{"/dev/pts", "devpts", "devpts", []string{"nosuid", "noexec", "newinstance", "ptmxmode=0666", "mode=0644"}},
		{MergingInit, "bind", agent, []string{"bind", "ro"}},
		{"/data", "bind", filepath.Join(i.directory(), "data"), []string{"rbind"}},
		{"/vendor/waydroid.prop", "bind", filepath.Join(runtime, "waydroid.prop"), []string{"bind", "ro"}},
		{"/run", "tmpfs", "tmpfs", []string{"nosuid", "nodev", "mode=755"}},
		{runtimeInside, "bind", filepath.Join(run, "session"), []string{"rbind"}},
		// Where Waydroid's audio HAL looks for PulseAudio (waydroid.pulse_runtime_path).
		{runtimeInside + "/pulse", "bind", gui.SoundSockets, []string{"rbind"}},
		{"/tmp", "tmpfs", "tmpfs", []string{"nodev"}},
		{"/var", "tmpfs", "tmpfs", []string{"nodev"}},
		{"/mnt_extra", "tmpfs", "tmpfs", []string{"nodev"}},
		{MacFolder, "bind", "/Users", []string{"rbind", "ro", "nosuid", "nodev", "noexec"}},
	}
	for _, device := range []string{"binder", "hwbinder", "vndbinder"} {
		s.Mounts = append(s.Mounts, mount{"/dev/" + device, "bind", filepath.Join(run, "binderfs", device), []string{"bind"}})
	}
	s.Linux = linux{
		CgroupsPath: i.cgroup(),
		Namespaces: []namespace{{Type: "pid"}, {Type: "mount"}, {Type: "ipc"}, {Type: "uts"}, {Type: "cgroup"},
			{Type: "network", Path: networkNamespace(i)}},
		Resources: resources{Devices: []deviceRule{{Allow: true, Access: "rwm"}}},
		Seccomp:   androidSeccomp,
	}
	return s
}

const initCommand = "/init"
