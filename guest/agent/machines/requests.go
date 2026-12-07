package machines

import (
	"encoding/json"
	"fmt"
	"os"
	"strings"
)

func Begin(forwards Forwards) {
	os.MkdirAll(runcRoot, 0o700)
	// Machines share the VM's network without privileges in it, so low ports and ping are opened to everyone.
	os.WriteFile("/proc/sys/net/ipv4/ip_unprivileged_port_start", []byte("0"), 0)
	os.WriteFile("/proc/sys/net/ipv4/ping_group_range", []byte("0 2147483647"), 0)
	go startMarked()
	go forwardPorts(forwards)
}

func Answer(words []string) (string, error) {
	switch {
	case len(words) == 6 && words[0] == "create":
		clockSetting := words[5]
		if clockSetting == "-" {
			clockSetting = ""
		}
		if err := create(words[1], words[2], words[3], words[4], clockSetting); err != nil {
			return "", err
		}
		return locked(start, words[1])
	case len(words) == 1 && words[0] == "list":
		infos := []Info{}
		for _, machine := range all() {
			infos = append(infos, machine.info())
		}
		return encode(infos)
	case len(words) == 2 && words[0] == "info":
		machine, err := load(words[1])
		if err != nil {
			return "", err
		}
		return encode(machine.info())
	case len(words) == 2 && words[0] == "start":
		return locked(start, words[1])
	case len(words) == 2 && words[0] == "stop":
		return locked(stop, words[1])
	case len(words) == 2 && words[0] == "delete":
		return locked(remove, words[1])
	case len(words) == 3 && words[0] == "clock":
		return changeClock(words[1], words[2])
	}
	return "", fmt.Errorf("unknown machine request %q", strings.Join(words, " "))
}

func locked(change func(string) error, name string) (string, error) {
	lifecycle.Lock()
	defer lifecycle.Unlock()
	return "ok", change(name)
}

func encode(value any) (string, error) {
	data, err := json.Marshal(value)
	return string(data), err
}
