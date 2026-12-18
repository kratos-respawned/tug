package android

import (
	"bufio"
	"bytes"
	"encoding/binary"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
)

const (
	bridge = "tug-android"
	// Waydroid's own network, so Android finds what it is used to.
	subnet  = "192.168.240"
	gateway = subnet + ".1"
)

var bridgeMutex sync.Mutex

// The bridge and its NAT, once per boot, also across agent restarts. Docker drops forwarded packets by default,
// so the bridge's are let through.
func ensureBridge() error {
	bridgeMutex.Lock()
	defer bridgeMutex.Unlock()
	if exec.Command("ip", "link", "show", bridge).Run() == nil {
		return nil
	}
	return run([][]string{
		{"ip", "link", "add", bridge, "type", "bridge"},
		{"ip", "addr", "add", gateway + "/24", "dev", bridge},
		{"iptables", "-t", "nat", "-A", "POSTROUTING", "-s", subnet + ".0/24", "!", "-o", bridge, "-j", "MASQUERADE"},
		{"iptables", "-I", "FORWARD", "-i", bridge, "-j", "ACCEPT"},
		{"iptables", "-I", "FORWARD", "-o", bridge, "-j", "ACCEPT"},
		{"ip", "link", "set", bridge, "up"},
	})
}

func networkNamespace(i Instance) string { return "/run/netns/" + i.containerID() }

// connect gives the instance a network namespace whose eth0 is a veth on the bridge.
func connect(i Instance) error {
	if err := ensureBridge(); err != nil {
		return err
	}
	host := fmt.Sprintf("tug-a%d", i.Slot)
	disconnect(i)
	// The kernel frees a namespace's veth a moment after its last process, so one may still be there.
	exec.Command("ip", "link", "del", host).Run()
	return run([][]string{
		{"ip", "netns", "add", i.containerID()},
		{"ip", "link", "add", host, "type", "veth", "peer", "name", "eth0", "netns", i.containerID()},
		{"ip", "link", "set", host, "master", bridge, "up"},
		{"ip", "-n", i.containerID(), "link", "set", "lo", "up"},
	})
}

func disconnect(i Instance) {
	exec.Command("ip", "netns", "del", i.containerID()).Run()
}

func run(commands [][]string) error {
	for _, command := range commands {
		if output, err := exec.Command(command[0], command[1:]...).CombinedOutput(); err != nil {
			return fmt.Errorf("%s: %s", strings.Join(command, " "), strings.TrimSpace(string(output)))
		}
	}
	return nil
}

// Android's ethernet service reads a static address for eth0 from this file, so no DHCP server is needed.
// The format is IpConfigStore's: Java DataOutputStream fields, version 3, keyed by interface name.
func writeAddress(i Instance) error {
	folder := filepath.Join(i.directory(), "data", "misc", "ethernet")
	if err := os.MkdirAll(folder, 0o770); err != nil {
		return err
	}
	for _, path := range []string{filepath.Dir(folder), folder} {
		os.Chown(path, 1000, 1000)
	}
	path := filepath.Join(folder, "ipconfig.txt")
	// Android 13 reads its own copy in the tethering module's folder, made from this file when missing; a copy from
	// the golden /data holds the template's address.
	os.Remove(filepath.Join(i.directory(), "data", "misc", "apexdata", "com.android.tethering", "misc", "ethernet", "ipconfig.txt"))
	if err := os.WriteFile(path, ipConfig(i.address(), gateway, nameserver()), 0o600); err != nil {
		return err
	}
	return os.Chown(path, 1000, 1000)
}

func ipConfig(address, gateway, dns string) []byte {
	var out bytes.Buffer
	text := func(value string) {
		binary.Write(&out, binary.BigEndian, uint16(len(value)))
		out.WriteString(value)
	}
	number := func(value int32) { binary.Write(&out, binary.BigEndian, value) }
	number(3)
	text("ipAssignment")
	text("STATIC")
	text("linkAddress")
	text(address)
	number(24)
	text("gateway")
	number(0)
	number(1)
	text(gateway)
	text("dns")
	text(dns)
	text("proxySettings")
	text("NONE")
	text("id")
	text("eth0")
	text("eos")
	return out.Bytes()
}

// The VM's own resolver, Tug's gateway on the Mac, reached through the NAT.
func nameserver() string {
	file, err := os.Open("/etc/resolv.conf")
	if err == nil {
		defer file.Close()
		for scanner := bufio.NewScanner(file); scanner.Scan(); {
			if fields := strings.Fields(scanner.Text()); len(fields) == 2 && fields[0] == "nameserver" {
				return fields[1]
			}
		}
	}
	return "1.1.1.1"
}
