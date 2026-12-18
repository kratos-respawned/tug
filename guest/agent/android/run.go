package android

import (
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"

	"golang.org/x/sys/unix"

	"tug/gui"
)

const (
	runc     = "/usr/bin/runc"
	runcRoot = "/run/tug/android/runc"
	// Long enough for tugd to answer every port try; a start replies with the port adb can reach.
	adbPublishWait = 15 * time.Second
	// PR_SET_MEMORY_MERGE from linux/prctl.h, Linux 6.4.
	setMemoryMerge = 67
)

type Forwards interface {
	Open(transport, address, port string) (id int, ok bool)
	Close(id int)
}

type running struct {
	pid       int
	exited    chan struct{}
	adb       net.Listener
	adbPort   int
	published chan struct{}
	pipes     []*os.File
	forward   int
	forwards  Forwards
	// Its launcher apps are being told to tugd (apps.go).
	watchingApps bool
	// The keyboard layout last set in it (keyboard.go).
	keyboard string
}

var (
	// Held across a whole start or stop, so two of them never interleave.
	lifecycle sync.Mutex
	state     sync.Mutex
	instances = map[string]*running{}
	forwards  Forwards
	halting   bool
)

// BecomeInit runs as the first process of an instance: it marks the memory of every process Android will fork
// for kernel samepage merging, then becomes Android's init. The mark survives execve and fork (Linux 6.7 and up).
func BecomeInit(command string) {
	if err := unix.Prctl(setMemoryMerge, 1, 0, 0, 0); err != nil {
		fmt.Fprintln(os.Stderr, "tug: no memory merging:", err)
	}
	err := syscall.Exec(command, []string{command}, os.Environ())
	fmt.Fprintln(os.Stderr, "tug: cannot start Android:", err)
	os.Exit(1)
}

func Begin(published Forwards) {
	forwards = published
	os.MkdirAll(runcRoot, 0o700)
	go startMarked()
}

func runningPid(name string) (int, bool) {
	state.Lock()
	defer state.Unlock()
	if found := instances[name]; found != nil {
		return found.pid, true
	}
	return 0, false
}

func start(name string) error {
	defer watchApps(name)
	instance, err := load(name)
	if err != nil && validName.MatchString(name) {
		if handed, err := handOutSpare(name); handed || err != nil {
			return err
		}
		instance, err = create(name)
	}
	if err != nil {
		return err
	}
	wantSpare = true
	if _, ok := runningPid(name); ok {
		return thaw(instance)
	}
	return boot(instance)
}

// boot cold-boots a stopped instance; afterBoot carries on once Android is up.
func boot(instance Instance) error {
	androidRoot, err := sharedRoot()
	if err != nil {
		return err
	}
	if err := writeProps(filepath.Join(runtime, "waydroid.prop")); err != nil {
		return err
	}
	if err := makeDevices(instance); err != nil {
		return err
	}
	if err := mergeFast(); err != nil {
		return err
	}
	pipes, err := holdInputPipes(instance)
	handedOver := false
	defer func() {
		if !handedOver {
			closeAll(pipes)
		}
	}()
	if err != nil {
		return err
	}
	if err := mountBinder(instance); err != nil {
		return err
	}
	session := filepath.Join(instance.runtimeDir(), "session")
	if err := gui.ArmAndroid(instance.Name, session, androidRoot, instance.cgroup()); err != nil {
		return err
	}
	if err := connect(instance); err != nil {
		return err
	}
	fresh := isEmpty(instance.data())
	if err := writeAddress(instance); err != nil {
		return err
	}
	agent, err := os.Executable()
	if err != nil {
		return err
	}
	if err := writeJSON(filepath.Join(instance.directory(), "config.json"), bundle(instance, androidRoot, agent)); err != nil {
		return err
	}
	exec.Command(runc, "--root", runcRoot, "delete", "--force", instance.containerID()).Run()
	console, err := os.Create(filepath.Join(instance.directory(), "console.log"))
	if err != nil {
		return err
	}
	defer console.Close()
	command := exec.Command(runc, "--root", runcRoot, "run", "--detach", "--bundle", instance.directory(), instance.containerID())
	command.Stdout, command.Stderr = console, console
	if err := command.Run(); err != nil {
		text, _ := os.ReadFile(console.Name())
		return fmt.Errorf("Android %s did not start: %s", instance.Name, strings.TrimSpace(string(text)))
	}
	if err := adopt(instance); err != nil {
		return err
	}
	state.Lock()
	found := instances[instance.Name]
	found.pipes = pipes
	state.Unlock()
	handedOver = true
	go afterBoot(instance, found, fresh)
	instance.Running = instance.Name != spareName
	return instance.save()
}

func isEmpty(folder string) bool {
	entries, err := os.ReadDir(folder)
	return err == nil && len(entries) == 0
}

// Watches a running instance's init, also one an earlier agent started, and publishes its adb port.
func adopt(instance Instance) error {
	output, err := exec.Command(runc, "--root", runcRoot, "state", instance.containerID()).Output()
	if err != nil {
		return fmt.Errorf("Android %s is not running", instance.Name)
	}
	var runcState struct {
		Pid    int
		Status string
	}
	if err := json.Unmarshal(output, &runcState); err != nil || (runcState.Status != "running" && runcState.Status != "paused") {
		return fmt.Errorf("Android %s is not running", instance.Name)
	}
	pidfd, err := unix.PidfdOpen(runcState.Pid, 0)
	if err != nil {
		return err
	}
	found := &running{pid: runcState.Pid, exited: make(chan struct{}), published: make(chan struct{})}
	state.Lock()
	instances[instance.Name] = found
	state.Unlock()
	go publishAdb(instance, found)
	go func() {
		for {
			if _, err := unix.Poll([]unix.PollFd{{Fd: int32(pidfd), Events: unix.POLLIN}}, -1); err != unix.EINTR {
				break
			}
		}
		unix.Close(pidfd)
		forget(found)
		close(found.exited)
	}()
	return nil
}

// relayAdb relays the VM's 127.0.0.1 at port to adbd in Android.
func relayAdb(instance Instance, port int) net.Listener {
	listener, err := net.Listen("tcp", "127.0.0.1:"+strconv.Itoa(port))
	if err != nil {
		log.Printf("Android %s: adb: %v", instance.Name, err)
		return nil
	}
	go func() {
		for {
			client, err := listener.Accept()
			if err != nil {
				return
			}
			go relay(client, net.JoinHostPort(instance.address(), strconv.Itoa(adbdPort)))
		}
	}()
	return listener
}

// publishAdb relays a port of the VM's 127.0.0.1 to adbd and asks tugd for the same port on the Mac's 127.0.0.1.
// Another Tug on this Mac may hold the slot's port, so it steps up until the Mac grants one. Not under the
// lifecycle lock: tugd answers only once it is connected, which an agent started with the VM waits for.
func publishAdb(instance Instance, found *running) {
	defer close(found.published)
	for try := 0; try < adbPortTries; try++ {
		port := instance.AdbPort() + try*adbPortStep
		listener := relayAdb(instance, port)
		if listener == nil {
			continue
		}
		id, ok := forwards.Open("tcp", "127.0.0.1", strconv.Itoa(port))
		if !ok {
			listener.Close()
			continue
		}
		state.Lock()
		_, current := nameOf(found)
		if current {
			found.adb, found.adbPort, found.forward = listener, port, id
		}
		state.Unlock()
		if !current {
			listener.Close()
			forwards.Close(id)
		}
		return
	}
	log.Printf("Android %s: the Mac publishes none of its adb ports", instance.Name)
}

// publishedAdbPort waits a while for a running instance's adb port; 0 when it has none.
func publishedAdbPort(name string) int {
	state.Lock()
	found := instances[name]
	state.Unlock()
	if found == nil || found.published == nil {
		return 0
	}
	select {
	case <-found.published:
	case <-time.After(adbPublishWait):
		return 0
	}
	state.Lock()
	defer state.Unlock()
	return found.adbPort
}

// nameOf finds a running instance's name, which a spare's hand-out changes. The caller holds state.
func nameOf(found *running) (string, bool) {
	for name, candidate := range instances {
		if candidate == found {
			return name, true
		}
	}
	return "", false
}

func relay(client net.Conn, target string) {
	defer client.Close()
	server, err := net.DialTimeout("tcp", target, 5*time.Second)
	if err != nil {
		return
	}
	defer server.Close()
	done := make(chan struct{})
	go func() {
		io.Copy(server, client)
		server.(*net.TCPConn).CloseWrite()
		close(done)
	}()
	io.Copy(client, server)
	<-done
}

// forget cleans up after an instance whose init has ended, before anyone waiting on it goes on; one that ended
// by itself, not through stop or the VM halting, stays stopped at the next boot.
func forget(found *running) {
	state.Lock()
	name, current := nameOf(found)
	if current {
		delete(instances, name)
	}
	stayStopped := current && !halting
	forward, pipes, adb := found.forward, found.pipes, found.adb
	state.Unlock()
	if !current {
		return
	}
	instance, err := read(name)
	if err != nil {
		log.Printf("Android %s: %v", name, err)
		return
	}
	if adb != nil {
		adb.Close()
	}
	closeAll(pipes)
	if forward != 0 {
		forwards.Close(forward)
	}
	exec.Command(runc, "--root", runcRoot, "delete", "--force", instance.containerID()).Run()
	disconnect(instance)
	exec.Command("umount", filepath.Join(instance.runtimeDir(), "binderfs")).Run()
	if stayStopped {
		instance.Running = false
		instance.save()
	}
}

func stop(name string) error {
	instance, err := load(name)
	if err != nil {
		return err
	}
	halt(instance)
	instance.Running = false
	return instance.save()
}

// remove deletes an instance and its /data, which frees its slot and so its address and adb port, and answers
// with the titles of the app windows it closed. The default instance keeps its open windows from a slip.
func remove(name string) ([]string, error) {
	instance, err := load(name)
	if err != nil {
		return nil, err
	}
	closed := []string{}
	if session, ok := gui.AndroidSession(name); ok {
		for _, window := range session.Windows {
			closed = append(closed, window.Title)
		}
	}
	if name == DefaultName && len(closed) > 0 {
		return nil, fmt.Errorf("close the windows of %s first: %s", name, strings.Join(closed, ", "))
	}
	halt(instance)
	gui.SetAndroidApps(name, nil, nil)
	return closed, os.RemoveAll(instance.directory())
}

// Android's init has no clean shutdown without a power HAL to ask it, so it is killed, as Waydroid's lxc-stop -k does.
func halt(instance Instance) {
	state.Lock()
	found := instances[instance.Name]
	state.Unlock()
	if found == nil {
		return
	}
	thaw(instance)
	exec.Command(runc, "--root", runcRoot, "kill", "--all", instance.containerID(), "KILL").Run()
	<-found.exited
}

func freeze(name string) error {
	instance, err := loadRunning(name)
	if err != nil {
		return err
	}
	return freezeAndCompress(instance)
}

func freezeAndCompress(instance Instance) error {
	if err := os.WriteFile(filepath.Join(instance.cgroupFiles(), "cgroup.freeze"), []byte("1"), 0); err != nil {
		return err
	}
	return compressFrozen(instance)
}

func thawNamed(name string) error {
	instance, err := loadRunning(name)
	if err != nil {
		return err
	}
	if err := mergeFast(); err != nil {
		return err
	}
	return thaw(instance)
}

func loadRunning(name string) (Instance, error) {
	instance, err := load(name)
	if _, ok := runningPid(name); err == nil && !ok {
		err = fmt.Errorf("Android %s is not running", name)
	}
	return instance, err
}

func thaw(instance Instance) error {
	return os.WriteFile(filepath.Join(instance.cgroupFiles(), "cgroup.freeze"), []byte("0"), 0)
}

// Instances marked running come back when the VM boots; one the agent finds still running is watched again.
func startMarked() {
	lifecycle.Lock()
	defer lifecycle.Unlock()
	for _, instance := range all() {
		if !instance.Running || adopt(instance) == nil {
			continue
		}
		if err := start(instance.Name); err != nil {
			log.Print(err)
		}
	}
}

// Keeps the marks, so the instances start again with the VM.
func StopAll() {
	lifecycle.Lock()
	defer lifecycle.Unlock()
	state.Lock()
	halting = true
	state.Unlock()
	for _, instance := range all() {
		halt(instance)
	}
}

func writeJSON(path string, value any) error {
	data, err := json.Marshal(value)
	if err != nil {
		return err
	}
	return os.WriteFile(path, data, 0o600)
}

func closeAll(files []*os.File) {
	for _, file := range files {
		file.Close()
	}
}
