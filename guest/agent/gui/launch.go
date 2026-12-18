package gui

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
	"time"

	"golang.org/x/sys/unix"
)

// What tugd's `gui run` asks for: a command in a machine, in a running container, or in a new container of an image.
// Desktop names a machine's app instead of a command.
type Request struct {
	Machine   string   `json:"machine"`
	Desktop   string   `json:"desktop"`
	Container string   `json:"container"`
	Image     string   `json:"image"`
	Command   []string `json:"command"`
	Directory string   `json:"directory"`
	Clock     string   `json:"clock"`
	User      string   `json:"user"`
	// "native" lets a machine's X11 programs draw at the Mac's 2x themselves instead of at 1x.
	X11Scale string `json:"x11Scale"`
}

// The machines package sets these: InMachine runs a command in a machine, starting the machine if it is
// stopped, and MachineRoot is where a machine's files are.
var (
	InMachine   func(machine, user string, command []string, directory string, env []string, output *os.File) (*exec.Cmd, error)
	MachineRoot func(machine string) string
)

const (
	dockerSocket = "/var/run/docker.sock"
	runcSocket   = "/run/tug/gui.sock"
	labelGUI     = "tug.gui"
	labelClock   = "tug.clock"
	containerTTL = 15 * time.Second
)

var dockerAPI = &http.Client{Transport: &http.Transport{
	DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
		return (&net.Dialer{}).DialContext(ctx, "unix", dockerSocket)
	},
}}

var (
	// Containers from `gui run --image`, waiting for tug-runc to ask for their session.
	waiting = map[string]chan *Session{}
	// Scopes of machines and Android instances whose default sockets wait for a first program, with the session
	// each next starts.
	armed = map[string]*Session{}
)

func MachineScope(machine string) string { return filepath.Join(root, "machines", machine) }

func MachineX11(machine string) string { return filepath.Join(MachineScope(machine), x11Folder) }

func MachineCgroup(machine string) string { return "/machines/" + machine }

// Run starts a session for tugd and returns it, still waiting for its host.
func Run(request Request) (Session, error) {
	name := ""
	if request.Desktop != "" {
		app, err := findApp(request.Machine, request.Desktop)
		if err != nil {
			return Session{}, err
		}
		request.Command, name = app.Command, app.Name
	}
	if len(request.Command) == 0 {
		return Session{}, fmt.Errorf("no command to run")
	}
	if request.X11Scale != "" && request.X11Scale != "mac" && (request.X11Scale != "native" || request.Machine == "") {
		return Session{}, fmt.Errorf("x11 scale %q: give mac, or native with a machine", request.X11Scale)
	}
	switch {
	case request.Machine != "":
		return runInMachine(request, name)
	case request.Container != "":
		return runInContainer(request)
	case request.Image != "":
		return runImage(request)
	}
	return Session{}, fmt.Errorf("give a machine, a container or an image")
}

func runInMachine(request Request, name string) (Session, error) {
	scope := MachineScope(request.Machine)
	display := freeDisplay(request.Machine)
	wayland, x11, err := sockets(scope, display)
	if err != nil {
		return Session{}, err
	}
	rootfs := MachineRoot(request.Machine)
	if name == "" {
		name = desktopName(rootfs, "", request.Command[0])
	}
	x11Scale := 1
	if request.X11Scale == "native" {
		x11Scale = 2
	}
	session := &Session{ID: newID(), Name: name, Machine: request.Machine, Command: request.Command, scope: scope,
		rootfs: rootfs, cgroup: MachineCgroup(request.Machine), display: display, x11Scale: x11Scale}
	err = start(session, wayland, x11)
	wayland.Close()
	x11.Close()
	if err != nil {
		return Session{}, err
	}
	logPath := filepath.Join(root, session.ID+".log")
	output, _ := os.Create(logPath)
	command, err := InMachine(request.Machine, request.User, request.Command, request.Directory, Env(display, false, x11Scale), output)
	if output != nil {
		output.Close()
	}
	if err != nil {
		Stop(session.ID, "exited")
		return Session{}, err
	}
	mutex.Lock()
	session.stopProgram = func() {
		command.Process.Signal(syscall.SIGTERM)
		os.Remove(logPath)
	}
	copied := *session
	mutex.Unlock()
	go func() {
		command.Wait()
		programsEnded(session, fmt.Sprintf(" (%s)", command.ProcessState)+lastLines(logPath))
	}()
	return copied, nil
}

// lastLines is the end of what a program wrote, each line on its own after a newline.
func lastLines(path string) string {
	const most, lines = 4096, 10
	file, err := os.Open(path)
	if err != nil {
		return ""
	}
	defer file.Close()
	end, _ := file.Seek(0, io.SeekEnd)
	start := max(end-most, 0)
	tail := make([]byte, end-start)
	file.ReadAt(tail, start)
	text := strings.TrimRight(string(tail), "\n")
	if text == "" {
		return ""
	}
	kept := strings.Split(text, "\n")
	return "\n" + strings.Join(kept[max(len(kept)-lines, 0):], "\n")
}

// The lowest display above 0 that no session of the machine uses; 0 is the machine's default session.
func freeDisplay(machine string) int {
	mutex.Lock()
	defer mutex.Unlock()
	for display := 1; ; display++ {
		used := false
		for _, session := range sessions {
			used = used || (session.Machine == machine && session.display == display)
		}
		if !used {
			return display
		}
	}
}

// ArmMachine makes a machine's default sockets, wayland-0 and X0. The first program that connects to either
// starts its session; when that session ends they wait for the next one.
func ArmMachine(machine string) error {
	return arm(Session{Name: machine, Machine: machine, scope: MachineScope(machine), rootfs: MachineRoot(machine), cgroup: MachineCgroup(machine)})
}

// ArmAndroid keeps an Android instance's Wayland socket ready in scope; its composer connects at every boot.
func ArmAndroid(name, scope, rootfs, cgroup string) error {
	return arm(Session{Name: name, Android: name, scope: scope, rootfs: rootfs, cgroup: cgroup})
}

// RenameAndroid gives an instance's session, and the one its next boot starts, the instance's new name, as when
// the spare is handed out.
func RenameAndroid(from, to string) {
	mutex.Lock()
	defer mutex.Unlock()
	for _, template := range armed {
		if template.Android == from {
			template.Name, template.Android = to, to
		}
	}
	for _, session := range sessions {
		if session.Android == from {
			session.Name, session.Android = to, to
		}
	}
	notify()
}

// AndroidSession is the session an instance's apps draw in, once its composer has connected, also while it has
// no window yet: Android's home draws nothing.
func AndroidSession(name string) (Session, bool) {
	mutex.Lock()
	defer mutex.Unlock()
	for _, session := range sessions {
		if session.Android == name {
			return *session, true
		}
	}
	return Session{}, false
}

func arm(template Session) error {
	mutex.Lock()
	defer mutex.Unlock()
	// A slot's next instance may have another name than the one that armed it.
	if armed := armed[template.scope]; armed != nil {
		armed.Name, armed.Android = template.Name, template.Android
		return nil
	}
	wayland, x11, err := sockets(template.scope, 0)
	if err != nil {
		return err
	}
	armed[template.scope] = &template
	go activate(&template, wayland, x11)
	return nil
}

func activate(template *Session, wayland, x11 *os.File) {
	ready := []unix.PollFd{{Fd: int32(wayland.Fd()), Events: unix.POLLIN}, {Fd: int32(x11.Fd()), Events: unix.POLLIN}}
	if _, err := unix.Poll(ready, -1); err != nil && err != unix.EINTR {
		return
	}
	if ready[0].Revents == 0 && ready[1].Revents == 0 {
		go activate(template, wayland, x11)
		return
	}
	mutex.Lock()
	name, android := template.Name, template.Android
	mutex.Unlock()
	session := &Session{ID: newID(), Name: name, Machine: template.Machine, Android: android, Command: []string{}, scope: template.scope,
		rootfs: template.rootfs, cgroup: template.cgroup, x11Scale: 1, hidden: true, programsLeft: true,
		rearm: func() { go activate(template, wayland, x11) }}
	if err := start(session, wayland, x11); err != nil {
		time.Sleep(time.Second)
		go activate(template, wayland, x11)
	}
}

func runInContainer(request Request) (Session, error) {
	found, err := inspect(request.Container)
	if err != nil {
		return Session{}, err
	}
	mutex.Lock()
	var session *Session
	for _, candidate := range sessions {
		if candidate.containerID == found.ID {
			session = candidate
		}
	}
	mutex.Unlock()
	if session == nil {
		return Session{}, fmt.Errorf("%s was not started with --label %s=true", request.Container, labelGUI)
	}
	exec := map[string]any{"Cmd": request.Command, "Env": Env(session.display, true, session.x11Scale), "WorkingDir": request.Directory}
	var created struct{ Id string }
	if err := postJSON("/containers/"+found.ID+"/exec", exec, &created); err != nil {
		return Session{}, err
	}
	if err := postJSON("/exec/"+created.Id+"/start", map[string]any{"Detach": true}, nil); err != nil {
		return Session{}, err
	}
	mutex.Lock()
	defer mutex.Unlock()
	return *session, nil
}

// runImage makes a container of the image with the GUI label, so tug-runc asks for its session as it starts.
func runImage(request Request) (Session, error) {
	labels := map[string]string{labelGUI: "true"}
	if request.Clock != "" {
		labels[labelClock] = request.Clock
	}
	config := map[string]any{
		"Image":      request.Image,
		"Cmd":        request.Command,
		"Labels":     labels,
		"WorkingDir": request.Directory,
		// Chromium and Electron crash in Docker's 64 MB /dev/shm.
		"HostConfig": map[string]any{"AutoRemove": true, "Binds": []string{"/Users:/Users"}, "ShmSize": 1 << 30},
	}
	var created struct{ Id string }
	err := postJSON("/containers/create", config, &created)
	if err != nil && strings.Contains(err.Error(), "No such image") {
		if err = pull(request.Image); err == nil {
			err = postJSON("/containers/create", config, &created)
		}
	}
	if err != nil {
		return Session{}, err
	}
	arrived := make(chan *Session, 1)
	mutex.Lock()
	waiting[created.Id] = arrived
	mutex.Unlock()
	defer func() {
		mutex.Lock()
		delete(waiting, created.Id)
		mutex.Unlock()
	}()
	if err := postJSON("/containers/"+created.Id+"/start", nil, nil); err != nil {
		return Session{}, err
	}
	select {
	case session := <-arrived:
		mutex.Lock()
		defer mutex.Unlock()
		return *session, nil
	case <-time.After(containerTTL):
		return Session{}, fmt.Errorf("the container of %s did not start", request.Image)
	}
}

// ForContainer starts the session of a container labelled tug.gui=true as runc creates it, and says what to add
// to its bundle: the session's folder, its X11 sockets, and the environment.
func ForContainer(id, rootfs, cgroup string, command []string) (mounts [][2]string, env []string, err error) {
	sessionID := newID()
	scope := filepath.Join(root, "containers", sessionID)
	wayland, x11, err := sockets(scope, 0)
	if err != nil {
		return nil, nil, err
	}
	name := containerName(id)
	if len(command) > 0 {
		name = desktopName(rootfs, "", command[0])
	}
	session := &Session{ID: sessionID, Name: name, Container: containerName(id), Command: command, scope: scope,
		rootfs: rootfs, cgroup: cgroup, x11Scale: 1, containerID: id, stopProgram: func() { go postJSON("/containers/"+id+"/stop", nil, nil) }}
	err = start(session, wayland, x11)
	wayland.Close()
	x11.Close()
	if err != nil {
		os.RemoveAll(scope)
		return nil, nil, err
	}
	mutex.Lock()
	if arrived := waiting[id]; arrived != nil {
		arrived <- session
	}
	mutex.Unlock()
	// Appended after the image's own environment, so an image's LANG wins.
	env = append(Env(0, true, 1), "LANG=C.UTF-8")
	return [][2]string{{scope, Inside}, {filepath.Join(scope, x11Folder), InsideX11}, {SoundSockets, SoundFolder}}, env, nil
}

// ContainerGone ends the session of a container runc deleted.
func ContainerGone(id string) {
	mutex.Lock()
	var ending []string
	for _, session := range sessions {
		if session.containerID == id {
			ending = append(ending, session.ID)
		}
	}
	mutex.Unlock()
	for _, sessionID := range ending {
		Stop(sessionID, "exited")
	}
}

func containerName(id string) string {
	data, err := os.ReadFile("/var/lib/docker/containers/" + id + "/config.v2.json")
	if err != nil {
		return id
	}
	var record struct{ Name string }
	json.Unmarshal(data, &record)
	return strings.TrimPrefix(record.Name, "/")
}

// serveRunc answers tug-runc: `container <id> <rootfs> <cgroup> <command as JSON>` as runc creates a labelled
// container, replied to with the mounts and environment as JSON, and `gone <id>` as runc deletes one.
func serveRunc() {
	os.Remove(runcSocket)
	listener, err := net.Listen("unix", runcSocket)
	if err != nil {
		return
	}
	os.Chmod(runcSocket, 0o600)
	for {
		conn, err := listener.Accept()
		if err != nil {
			continue
		}
		go func() {
			defer conn.Close()
			line, _ := bufio.NewReader(conn).ReadString('\n')
			word, rest, _ := strings.Cut(strings.TrimSpace(line), " ")
			switch word {
			case "container":
				id, rest, _ := strings.Cut(rest, " ")
				rootfs, rest, _ := strings.Cut(rest, " ")
				cgroup, commandJSON, _ := strings.Cut(rest, " ")
				var command []string
				json.Unmarshal([]byte(commandJSON), &command)
				mounts, env, err := ForContainer(id, rootfs, cgroup, command)
				if err != nil {
					fmt.Fprintf(conn, "error: %s\n", err)
					return
				}
				reply, _ := json.Marshal(map[string]any{"mounts": mounts, "env": env})
				fmt.Fprintf(conn, "%s\n", reply)
			case "gone":
				ContainerGone(rest)
				fmt.Fprintln(conn, "ok")
			}
		}()
	}
}

type container struct {
	ID string `json:"Id"`
}

func inspect(name string) (container, error) {
	var found container
	response, err := dockerAPI.Get("http://docker/containers/" + url.PathEscape(name) + "/json")
	if err != nil {
		return found, err
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return found, fmt.Errorf("no container named %s", name)
	}
	return found, json.NewDecoder(response.Body).Decode(&found)
}

func pull(image string) error {
	response, err := dockerAPI.Post("http://docker/images/create?fromImage="+url.QueryEscape(image), "", nil)
	if err != nil {
		return err
	}
	defer response.Body.Close()
	io.Copy(io.Discard, response.Body)
	if response.StatusCode != http.StatusOK {
		return fmt.Errorf("cannot pull %s", image)
	}
	return nil
}

func postJSON(path string, body any, into any) error {
	var data []byte
	if body != nil {
		data, _ = json.Marshal(body)
	}
	response, err := dockerAPI.Post("http://docker"+path, "application/json", bytes.NewReader(data))
	if err != nil {
		return err
	}
	defer response.Body.Close()
	if response.StatusCode >= 300 {
		var failure struct{ Message string }
		json.NewDecoder(response.Body).Decode(&failure)
		return fmt.Errorf("%s", failure.Message)
	}
	if into != nil {
		return json.NewDecoder(response.Body).Decode(into)
	}
	return nil
}

// desktopName is the Name of the app's .desktop entry in rootfs, found by app id, by the command's file name, or by
// the command its Exec runs; otherwise the command's file name.
func desktopName(rootfs, appID, command string) string {
	program := filepath.Base(command)
	folder := filepath.Join(rootfs, "usr/share/applications")
	if appID != "" {
		if name := entryName(filepath.Join(folder, appID+".desktop"), ""); name != "" {
			return name
		}
	}
	if program == "." {
		return ""
	}
	if name := entryName(filepath.Join(folder, program+".desktop"), program); name != "" {
		return name
	}
	entries, _ := os.ReadDir(folder)
	for _, entry := range entries {
		if name := entryName(filepath.Join(folder, entry.Name()), program); name != "" {
			return name
		}
	}
	return program
}

// entryName reads Name from a .desktop file's main section, when its Exec runs program or program is "".
func entryName(path, program string) string {
	data, err := os.ReadFile(path)
	if err != nil {
		return ""
	}
	name, runs, main := "", program == "", false
	for _, line := range strings.Split(string(data), "\n") {
		line = strings.TrimSpace(line)
		if strings.HasPrefix(line, "[") {
			main = line == "[Desktop Entry]"
			continue
		}
		switch {
		case !main:
		case strings.HasPrefix(line, "Name="):
			name = strings.TrimPrefix(line, "Name=")
		case strings.HasPrefix(line, "Exec=") && program != "":
			fields := strings.Fields(strings.TrimPrefix(line, "Exec="))
			runs = len(fields) > 0 && filepath.Base(fields[0]) == program
		case line == "NoDisplay=true":
			return ""
		}
	}
	if !runs {
		return ""
	}
	return name
}
