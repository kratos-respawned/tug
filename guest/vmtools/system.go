package main

import (
	"bufio"
	"encoding/binary"
	"encoding/hex"
	"errors"
	"fmt"
	"log"
	"net"
	"os"
	"os/exec"
	"os/user"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"

	"golang.org/x/sys/unix"
)

const (
	rosettaFolder = "/run/rosetta"
	// The ELF header of an x86-64 executable and the mask over it, as Apple documents for Rosetta in Linux VMs.
	rosettaRule = `:rosetta:M::\x7fELF\x02\x01\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\x00\x3e\x00:` +
		`\xff\xff\xff\xff\xff\xfe\xfe\x00\xff\xff\xff\xff\xff\xff\xff\xff\xfe\xff\xff\xff:` + rosettaFolder + `/rosetta:CF`
)

func setClock(macTime int64) error {
	behind := time.Duration(macTime - time.Now().UnixNano())
	moment := unix.NsecToTimespec(macTime)
	if err := unix.ClockSettime(unix.CLOCK_REALTIME, &moment); err != nil {
		return err
	}
	log.Printf("clock set to the Mac's, it was off by %v", behind.Round(time.Millisecond))
	return nil
}

func mountHome(home string) error {
	if home == "" || isMounted(home) {
		return nil
	}
	if err := os.MkdirAll(home, 0o755); err != nil {
		return err
	}
	return unix.Mount("mac", home, "virtiofs", 0, "")
}

// pointAtMac names the NAT gateway host.docker.internal, as the Mac answers there.
func pointAtMac() error {
	gateway, err := defaultGateway()
	if err != nil {
		return err
	}
	hosts, err := os.ReadFile("/etc/hosts")
	if err != nil {
		return err
	}
	var kept []string
	for _, line := range strings.Split(strings.TrimRight(string(hosts), "\n"), "\n") {
		if fields := strings.Fields(line); len(fields) < 2 || fields[len(fields)-1] != "host.docker.internal" {
			kept = append(kept, line)
		}
	}
	updated := strings.Join(append(kept, gateway+"\thost.docker.internal"), "\n") + "\n"
	if updated == string(hosts) {
		return nil
	}
	// Rewritten in place, not replaced, so the file keeps its SELinux label.
	return os.WriteFile("/etc/hosts", []byte(updated), 0o644)
}

func defaultGateway() (string, error) {
	routes, err := os.Open("/proc/net/route")
	if err != nil {
		return "", err
	}
	defer routes.Close()
	lines := bufio.NewScanner(routes)
	for lines.Scan() {
		fields := strings.Fields(lines.Text())
		if len(fields) < 3 || fields[1] != "00000000" {
			continue
		}
		raw, err := hex.DecodeString(fields[2])
		if err != nil || len(raw) != 4 {
			continue
		}
		address := make(net.IP, 4)
		binary.BigEndian.PutUint32(address, binary.LittleEndian.Uint32(raw))
		return address.String(), nil
	}
	return "", errors.New("no default route yet")
}

func registerRosetta() error {
	if _, err := os.Stat("/proc/sys/fs/binfmt_misc/rosetta"); err == nil {
		return nil
	}
	if !isMounted(rosettaFolder) {
		if err := os.MkdirAll(rosettaFolder, 0o755); err != nil {
			return err
		}
		if err := unix.Mount("rosetta", rosettaFolder, "virtiofs", unix.MS_RDONLY, ""); err != nil {
			// The helper shares Rosetta only when the Mac has it installed.
			return nil
		}
	}
	if _, err := os.Stat("/proc/sys/fs/binfmt_misc/register"); err != nil {
		if err := unix.Mount("binfmt_misc", "/proc/sys/fs/binfmt_misc", "binfmt_misc", 0, ""); err != nil {
			return err
		}
	}
	return os.WriteFile("/proc/sys/fs/binfmt_misc/register", []byte(rosettaRule), 0)
}

func isMounted(folder string) bool {
	mounts, err := os.ReadFile("/proc/self/mountinfo")
	if err != nil {
		return false
	}
	escaped := strings.NewReplacer(" ", `\040`, "\t", `\011`, "\n", `\012`, `\`, `\134`).Replace(filepath.Clean(folder))
	for _, line := range strings.Split(string(mounts), "\n") {
		if fields := strings.Fields(line); len(fields) > 4 && fields[4] == escaped {
			return true
		}
	}
	return false
}

func startClipboardAgents() error {
	var failed []string
	for _, name := range desktopUsers() {
		account, err := user.Lookup(name)
		if err != nil {
			failed = append(failed, err.Error())
			continue
		}
		uid, _ := strconv.ParseUint(account.Uid, 10, 32)
		gid, _ := strconv.ParseUint(account.Gid, 10, 32)
		// As the user, not through systemctl --machine, which SELinux on Fedora refuses to a system service.
		agent := exec.Command("systemctl", "--user", "start", "spice-vdagent.service")
		agent.Env = []string{"XDG_RUNTIME_DIR=/run/user/" + account.Uid}
		agent.SysProcAttr = &syscall.SysProcAttr{Credential: &syscall.Credential{Uid: uint32(uid), Gid: uint32(gid)}}
		if output, err := agent.CombinedOutput(); err != nil {
			failed = append(failed, fmt.Sprintf("%s: %s", name, strings.TrimSpace(string(output))))
		}
	}
	if len(failed) > 0 {
		return errors.New(strings.Join(failed, "; "))
	}
	return nil
}

// desktopUsers are the users with a graphical login session, read from logind's session files.
func desktopUsers() []string {
	files, _ := filepath.Glob("/run/systemd/sessions/*")
	seen := map[string]bool{}
	var users []string
	for _, file := range files {
		session, err := os.ReadFile(file)
		if err != nil {
			continue
		}
		values := map[string]string{}
		for _, line := range strings.Split(string(session), "\n") {
			if key, value, found := strings.Cut(line, "="); found {
				values[key] = value
			}
		}
		name := values["USER"]
		if values["CLASS"] == "user" && (values["TYPE"] == "wayland" || values["TYPE"] == "x11") && !seen[name] {
			seen[name] = true
			users = append(users, name)
		}
	}
	return users
}
