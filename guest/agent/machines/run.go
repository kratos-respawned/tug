package machines

import (
	"encoding/json"
	"fmt"
	"io"
	"log"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"golang.org/x/sys/unix"

	"tug/clock"
	"tug/gui"
	"tug/x86"
)

const (
	runc     = "/usr/bin/runc"
	runcRoot = "/run/tug/machines"
	// SIGRTMIN+3 in glibc's numbering, systemd's request to halt; runc does not know the name.
	haltSignal = "37"
	// Busybox init, which Alpine machines run, powers off on SIGUSR2.
	poweroffSignal = "SIGUSR2"
	stopPatience   = 10 * time.Second
)

type instance struct {
	pid    int
	exited chan struct{}
}

var (
	// Held across a whole start, stop or delete, so two of them never interleave.
	lifecycle sync.Mutex
	state     sync.Mutex
	running   = map[string]*instance{}
	halting   bool
	watchers  = map[chan int]bool{}
)

func runningPid(name string) (int, bool) {
	state.Lock()
	defer state.Unlock()
	if found := running[name]; found != nil {
		return found.pid, true
	}
	return 0, false
}

func start(name string) error {
	machine, err := load(name)
	if err != nil {
		return err
	}
	if _, ok := runningPid(name); ok {
		return nil
	}
	dir := directory(name)
	offset := int64(0)
	if machine.Clock != "" {
		if offset, err = clock.Offset(machine.Clock, time.Now()); err != nil {
			return err
		}
	}
	if err := writeHosts(machine); err != nil {
		return err
	}
	if err := gui.ArmMachine(name); err != nil {
		return err
	}
	if err := writeJSON(filepath.Join(dir, "config.json"), bundle(machine, offset, x86.Default())); err != nil {
		return err
	}
	exec.Command(runc, "--root", runcRoot, "delete", "--force", name).Run()
	if err := delegateCgroup(name); err != nil {
		return err
	}
	console, err := os.Create(filepath.Join(dir, "console.log"))
	if err != nil {
		return err
	}
	defer console.Close()
	command := exec.Command(runc, "--root", runcRoot, "run", "--detach", "--bundle", dir, name)
	command.Stdout, command.Stderr = console, console
	if err := command.Run(); err != nil {
		text, _ := os.ReadFile(filepath.Join(dir, "console.log"))
		return fmt.Errorf("%s did not start: %s", name, strings.TrimSpace(string(text)))
	}
	if err := adopt(name); err != nil {
		return err
	}
	if familyOrNone(machine.Image) != "alpine" {
		waitForSystemd(name)
	}
	machine.Running = true
	return machine.save()
}

// systemd in the machine runs its own cgroup tree, so the machine's root owns the cgroup it starts in.
func delegateCgroup(name string) error {
	dir := cgroupOf(name)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return err
	}
	for _, path := range []string{dir, dir + "/cgroup.procs", dir + "/cgroup.threads", dir + "/cgroup.subtree_control"} {
		if err := os.Chown(path, firstID, firstID); err != nil {
			return err
		}
	}
	return nil
}

// The user's systemctl fails until systemd listens on the D-Bus socket, a few tens of milliseconds after start.
func waitForSystemd(name string) {
	pid, _ := runningPid(name)
	socket := fmt.Sprintf("/proc/%d/root/run/dbus/system_bus_socket", pid)
	for deadline := time.Now().Add(5 * time.Second); time.Now().Before(deadline); time.Sleep(5 * time.Millisecond) {
		if _, err := os.Stat(socket); err == nil {
			return
		}
	}
}

// Watches a running machine's init, also one an earlier agent started.
func adopt(name string) error {
	output, err := exec.Command(runc, "--root", runcRoot, "state", name).Output()
	if err != nil {
		return fmt.Errorf("%s is not running", name)
	}
	var runcState struct {
		Pid    int
		Status string
	}
	if err := json.Unmarshal(output, &runcState); err != nil || runcState.Status != "running" {
		return fmt.Errorf("%s is not running", name)
	}
	pidfd, err := unix.PidfdOpen(runcState.Pid, 0)
	if err != nil {
		return err
	}
	found := &instance{pid: runcState.Pid, exited: make(chan struct{})}
	state.Lock()
	running[name] = found
	state.Unlock()
	countChanged()
	select {
	case machineStarted <- struct{}{}:
	default:
	}
	go func() {
		for {
			if _, err := unix.Poll([]unix.PollFd{{Fd: int32(pidfd), Events: unix.POLLIN}}, -1); err != unix.EINTR {
				break
			}
		}
		unix.Close(pidfd)
		close(found.exited)
		forget(name, found, true)
	}()
	return nil
}

// A machine that ended by itself, say through poweroff inside it, stays stopped at the next boot.
func forget(name string, found *instance, endedByItself bool) {
	state.Lock()
	current := running[name] == found
	if current {
		delete(running, name)
	}
	stayStopped := endedByItself && current && !halting
	state.Unlock()
	if !current {
		return
	}
	exec.Command(runc, "--root", runcRoot, "delete", "--force", name).Run()
	countChanged()
	if machine, err := load(name); err == nil && stayStopped {
		machine.Running = false
		machine.save()
	}
}

func stop(name string) error {
	machine, err := load(name)
	if err != nil {
		return err
	}
	halt(machine)
	machine.Running = false
	return machine.save()
}

func halt(machine Machine) {
	state.Lock()
	found := running[machine.Name]
	state.Unlock()
	if found == nil {
		return
	}
	signal := haltSignal
	if familyOrNone(machine.Image) == "alpine" {
		signal = poweroffSignal
	}
	exec.Command(runc, "--root", runcRoot, "kill", machine.Name, signal).Run()
	select {
	case <-found.exited:
	case <-time.After(stopPatience):
		exec.Command(runc, "--root", runcRoot, "kill", machine.Name, "KILL").Run()
		<-found.exited
	}
	forget(machine.Name, found, false)
}

func familyOrNone(image string) string {
	family, _ := familyOf(image)
	return family
}

func remove(name string) error {
	machine, err := load(name)
	if err != nil {
		return err
	}
	halt(machine)
	os.RemoveAll(gui.MachineScope(name))
	err = os.RemoveAll(directory(name))
	gui.MachinesChanged()
	return err
}

func changeClock(name, when string) (string, error) {
	machine, err := load(name)
	if err != nil {
		return "", err
	}
	pid, ok := runningPid(name)
	if !ok {
		return "", fmt.Errorf("%s is not running", name)
	}
	if when == "reset" {
		when = machine.Clock
		if when == "" {
			when = "+0s"
		}
	}
	offset, err := clock.Offset(when, time.Now())
	if err != nil {
		return "", err
	}
	if err := clock.Set(pid, offset); err != nil {
		return "", err
	}
	return fmt.Sprintf("%s %d", name, offset), nil
}

// Machines marked running come back when the VM boots; one the agent finds still running is watched again.
func startMarked() {
	lifecycle.Lock()
	defer lifecycle.Unlock()
	for _, machine := range all() {
		if !machine.Running || adopt(machine.Name) == nil {
			continue
		}
		if err := start(machine.Name); err != nil {
			log.Print(err)
		}
	}
}

// Keeps the marks, so the machines start again with the VM.
func StopAll() {
	lifecycle.Lock()
	defer lifecycle.Unlock()
	state.Lock()
	halting = true
	state.Unlock()
	var stopping sync.WaitGroup
	for _, machine := range all() {
		stopping.Add(1)
		go func() {
			defer stopping.Done()
			halt(machine)
		}()
	}
	stopping.Wait()
}

func countChanged() {
	state.Lock()
	defer state.Unlock()
	for watcher := range watchers {
		select {
		case <-watcher:
		default:
		}
		watcher <- len(running)
	}
}

func Watch(host io.Writer) {
	counts := make(chan int, 1)
	state.Lock()
	watchers[counts] = true
	counts <- len(running)
	state.Unlock()
	for count := range counts {
		if _, err := fmt.Fprintf(host, "machines %d\n", count); err != nil {
			break
		}
	}
	state.Lock()
	delete(watchers, counts)
	state.Unlock()
}

func writeHosts(machine Machine) error {
	hosts := "127.0.0.1\tlocalhost\n::1\tlocalhost ip6-localhost ip6-loopback\n127.0.1.1\t" + machine.Name + "\n"
	if gateway := bootParameter("tug.gateway"); gateway != "" {
		hosts += gateway + "\thost.docker.internal gateway.docker.internal\n"
	}
	return os.WriteFile(filepath.Join(directory(machine.Name), "hosts"), []byte(hosts), 0o644)
}

func bootParameter(name string) string {
	commandLine, _ := os.ReadFile("/proc/cmdline")
	for _, word := range strings.Fields(string(commandLine)) {
		if value, found := strings.CutPrefix(word, name+"="); found {
			return value
		}
	}
	return ""
}
