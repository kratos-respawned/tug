// Package gui runs app sessions: one Wayland compositor per session, its sockets shared into the machine or
// container whose programs draw there, and the Mac window host's connection handed to it (research/linux-gui-plan.md,
// 2.3 and phase 3; the protocol is docs/window-protocol.md).
package gui

import (
	"encoding/binary"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"

	"golang.org/x/sys/unix"

	"tug/vsock"
)

const (
	root       = "/run/tug/gui"
	hostPort   = 1025
	helloType  = 1
	byeType    = 26
	maxHello   = 64 << 10
	helloWait  = 5 * time.Second
	compositor = "/usr/bin/tug-compositor"
	// A session whose programs are gone ends after this, so a program that restarts itself keeps its windows.
	idleGrace = 3 * time.Second
	// How long tug app run waits for a first window before it leaves the session to start in its own time.
	windowPatience = 10 * time.Second
)

type Window struct {
	ID     int     `json:"id"`
	Title  string  `json:"title"`
	Width  int     `json:"width"`
	Height int     `json:"height"`
	Scale  float64 `json:"scale"`
	AppID  string  `json:"appId,omitempty"`
}

type Session struct {
	ID        string `json:"id"`
	Name      string `json:"name"`
	AppID     string `json:"appId"`
	Machine   string `json:"machine,omitempty"`
	Container string `json:"container,omitempty"`
	// The Android instance whose apps draw here; each app's windows go to a host that claims its app id.
	Android   string    `json:"android,omitempty"`
	Claims    []string  `json:"claims,omitempty"`
	Command   []string  `json:"command"`
	Host      string    `json:"host"`
	StartedAt time.Time `json:"startedAt"`
	Windows   []Window  `json:"windows"`

	scope    string
	rootfs   string
	cgroup   string
	display  int
	x11Scale int
	// A session a program started by connecting stays out of the list until it has a window, so the Mac
	// opens no app for a program that draws nothing.
	hidden       bool
	containerID  string
	control      *os.File
	process      *os.Process
	clients      int
	programsLeft bool
	programExit  string
	idleSince    time.Time
	stopProgram  func()
	ended        chan struct{}
	// Set on a machine's default session: its sockets are kept and armed again when it ends.
	rearm func()
}

var (
	mutex    sync.Mutex
	sessions = map[string]*Session{}
	counter  int
	watchers = map[chan struct{}]bool{}
)

// Begin listens for Mac window hosts and for tug-runc's requests.
func Begin() {
	os.MkdirAll(root, 0o755)
	go acceptHosts()
	go serveRunc()
	go endIdle()
	go relaySound()
	go watchApps()
}

func List() []Session {
	mutex.Lock()
	defer mutex.Unlock()
	list := []Session{}
	for _, session := range sessions {
		if !session.hidden {
			list = append(list, *session)
		}
	}
	sort.Slice(list, func(i, j int) bool { return list[i].StartedAt.Before(list[j].StartedAt) })
	return list
}

// Watch writes the session list at once and after every change, until the host hangs up.
func Watch(host io.Writer) {
	changed := make(chan struct{}, 1)
	mutex.Lock()
	watchers[changed] = true
	mutex.Unlock()
	defer func() {
		mutex.Lock()
		delete(watchers, changed)
		mutex.Unlock()
	}()
	last := ""
	for {
		data, _ := json.Marshal(List())
		if text := string(data); text != last {
			if _, err := fmt.Fprintf(host, "gui %s\n", text); err != nil {
				return
			}
			last = text
		}
		<-changed
	}
}

// Called with mutex held.
func notify() {
	for watcher := range watchers {
		select {
		case watcher <- struct{}{}:
		default:
		}
	}
}

// start runs a compositor for a new session whose sockets wait in scope as wayland-<display> and .X11-unix/X<display>.
func start(session *Session, wayland, x11 *os.File) error {
	pair, err := unix.Socketpair(unix.AF_UNIX, unix.SOCK_SEQPACKET|unix.SOCK_CLOEXEC, 0)
	if err != nil {
		return err
	}
	ours, theirs := os.NewFile(uintptr(pair[0]), "gui session"), os.NewFile(uintptr(pair[1]), "gui agent")
	defer theirs.Close()
	command := exec.Command(compositor, session.ID, session.Name, fmt.Sprint(session.display), session.cgroup)
	command.Env = append(os.Environ(), fmt.Sprintf("TUG_X11_SCALE=%d", session.x11Scale))
	if session.Android != "" {
		command.Env = append(command.Env, "TUG_ANDROID=1")
	}
	command.ExtraFiles = []*os.File{theirs, wayland, x11}
	command.Stderr = os.Stderr
	if err := command.Start(); err != nil {
		ours.Close()
		return err
	}
	session.control = ours
	session.process = command.Process
	session.Host = "waiting"
	session.StartedAt = time.Now().UTC().Truncate(time.Second)
	session.Windows = []Window{}
	session.ended = make(chan struct{})
	mutex.Lock()
	sessions[session.ID] = session
	notify()
	mutex.Unlock()
	go listen(session)
	go func() {
		command.Wait()
		finish(session)
	}()
	return nil
}

func newID() string {
	mutex.Lock()
	defer mutex.Unlock()
	counter++
	return fmt.Sprintf("s%d", counter)
}

// listen reads what the compositor reports: its windows and host, or that it ended by itself.
func listen(session *Session) {
	buffer := make([]byte, 1<<20)
	for {
		n, err := session.control.Read(buffer)
		if err != nil || n == 0 {
			return
		}
		word, rest, _ := strings.Cut(string(buffer[:n]), " ")
		if word != "state" {
			continue
		}
		var state struct {
			AppID   string   `json:"appId"`
			Host    string   `json:"host"`
			Clients int      `json:"clients"`
			Claims  []string `json:"claims"`
			Windows []Window `json:"windows"`
		}
		if json.Unmarshal([]byte(rest), &state) != nil {
			continue
		}
		mutex.Lock()
		if session.hidden && len(state.Windows) > 0 {
			if name := desktopName(session.rootfs, state.AppID, ""); name != "" {
				session.Name = name
			} else if state.AppID != "" {
				session.Name = state.AppID
			}
			session.control.Write([]byte("name " + session.Name))
			session.hidden = false
		}
		session.AppID, session.Host, session.clients, session.Windows = state.AppID, state.Host, state.Clients, state.Windows
		session.Claims = state.Claims
		notify()
		mutex.Unlock()
	}
}

// Stop ends a session: the host is told why, the compositor exits, and the session's programs are stopped.
func Stop(id, reason string) error {
	mutex.Lock()
	session := sessions[id]
	mutex.Unlock()
	if session == nil {
		return fmt.Errorf("no session %s", id)
	}
	session.control.Write([]byte("stop " + reason))
	select {
	case <-session.ended:
	case <-time.After(15 * time.Second):
		session.process.Kill()
		<-session.ended
	}
	return nil
}

// finish runs once the compositor has exited, whoever ended the session.
func finish(session *Session) {
	mutex.Lock()
	delete(sessions, session.ID)
	notify()
	stopProgram := session.stopProgram
	mutex.Unlock()
	session.control.Close()
	if stopProgram != nil {
		stopProgram()
	}
	if session.rearm != nil {
		session.rearm()
	} else {
		os.Remove(filepath.Join(session.scope, fmt.Sprintf("wayland-%d", session.display)))
		os.Remove(filepath.Join(session.scope, x11Folder, fmt.Sprintf("X%d", session.display)))
		if session.Machine == "" {
			os.RemoveAll(session.scope)
		}
	}
	close(session.ended)
}

// WaitForWindow waits until the session shows a window, or windowPatience at most, and fails if the session
// ends first, saying how its program ended.
func WaitForWindow(id string) error {
	changed := make(chan struct{}, 1)
	mutex.Lock()
	session := sessions[id]
	watchers[changed] = true
	mutex.Unlock()
	defer func() {
		mutex.Lock()
		delete(watchers, changed)
		mutex.Unlock()
	}()
	if session == nil {
		return fmt.Errorf("no session %s", id)
	}
	patience := time.After(windowPatience)
	for {
		mutex.Lock()
		shown := len(session.Windows) > 0
		mutex.Unlock()
		if shown {
			return nil
		}
		select {
		case <-session.ended:
			mutex.Lock()
			defer mutex.Unlock()
			return fmt.Errorf("%s ended before it showed a window%s", session.Name, session.programExit)
		case <-changed:
		case <-patience:
			return nil
		}
	}
}

// programsEnded marks that what the session was started for has exited; the session ends once its windows
// and connections are gone too.
func programsEnded(session *Session, exit string) {
	mutex.Lock()
	session.programsLeft = true
	session.programExit = exit
	mutex.Unlock()
}

// endIdle ends sessions with no programs, no connections and no windows left.
func endIdle() {
	for range time.Tick(time.Second) {
		var idle []string
		mutex.Lock()
		for id, session := range sessions {
			if session.programsLeft && session.clients == 0 && len(session.Windows) == 0 {
				if session.idleSince.IsZero() {
					session.idleSince = time.Now()
				} else if time.Since(session.idleSince) > idleGrace {
					idle = append(idle, id)
				}
			} else {
				session.idleSince = time.Time{}
			}
		}
		mutex.Unlock()
		for _, id := range idle {
			go Stop(id, "exited")
		}
	}
}

// listener makes a socket a session's programs connect to, open to every user of the machine that sees it.
func listener(path string) (*os.File, error) {
	os.Remove(path)
	socket, err := net.ListenUnix("unix", &net.UnixAddr{Name: path, Net: "unix"})
	if err != nil {
		return nil, err
	}
	socket.SetUnlinkOnClose(false)
	file, err := socket.File()
	socket.Close()
	if err != nil {
		return nil, err
	}
	return file, os.Chmod(path, 0o777)
}

// sockets makes the Wayland and X11 sockets of display n in scope.
func sockets(scope string, display int) (*os.File, *os.File, error) {
	if err := os.MkdirAll(filepath.Join(scope, x11Folder), 0o755); err != nil {
		return nil, nil, err
	}
	wayland, err := listener(filepath.Join(scope, fmt.Sprintf("wayland-%d", display)))
	if err != nil {
		return nil, nil, err
	}
	x11, err := listener(filepath.Join(scope, x11Folder, fmt.Sprintf("X%d", display)))
	if err != nil {
		wayland.Close()
		return nil, nil, err
	}
	return wayland, x11, nil
}

// acceptHosts hands each Mac window host to the session its hello names.
func acceptHosts() {
	listener, err := vsock.Listen(hostPort)
	if err != nil {
		log.Print(err)
		return
	}
	for {
		conn, err := listener.Accept()
		if err != nil {
			continue
		}
		go handOver(conn)
	}
}

func handOver(conn vsock.Conn) {
	conn.SetReadDeadline(time.Now().Add(helloWait))
	header := make([]byte, 12)
	if _, err := io.ReadFull(conn, header); err != nil {
		drainAndLeave(conn)
		return
	}
	length := binary.LittleEndian.Uint32(header)
	if binary.LittleEndian.Uint16(header[4:]) != helloType || length > maxHello {
		bye(conn, "protocol error")
		return
	}
	payload := make([]byte, length)
	if _, err := io.ReadFull(conn, payload); err != nil {
		drainAndLeave(conn)
		return
	}
	conn.SetReadDeadline(time.Time{})
	var hello struct{ Session string }
	json.Unmarshal(payload, &hello)
	mutex.Lock()
	session := sessions[hello.Session]
	mutex.Unlock()
	if session == nil {
		bye(conn, "no such session")
		return
	}
	raw, err := conn.SyscallConn()
	if err == nil {
		raw.Control(func(fd uintptr) {
			err = unix.Sendmsg(int(session.control.Fd()), append([]byte("host "), payload...), unix.UnixRights(int(fd)), nil, 0)
		})
	}
	if err != nil {
		bye(conn, "no such session")
		return
	}
	conn.Close()
	if session.Android != "" && AndroidKeyboard != nil {
		var keys struct{ Keyboard struct{ Layout, Variant string } }
		json.Unmarshal(payload, &keys)
		go AndroidKeyboard(session.Android, keys.Keyboard.Layout, keys.Keyboard.Variant)
	}
}

// AndroidKeyboard sets an instance's keyboard layout to the Mac's, which each host says in its hello.
var AndroidKeyboard func(instance, layout, variant string)

// bye answers a host the agent cannot serve, and waits for it to hang up first.
func bye(conn vsock.Conn, reason string) {
	payload, _ := json.Marshal(map[string]string{"reason": reason})
	message := make([]byte, 12, 12+len(payload))
	binary.LittleEndian.PutUint32(message, uint32(len(payload)))
	binary.LittleEndian.PutUint16(message[4:], byeType)
	conn.Write(append(message, payload...))
	drainAndLeave(conn)
}

// libkrun spins a core for 5 s on a connection the guest closes first, so the guest reads until the host hangs up.
func drainAndLeave(conn vsock.Conn) {
	conn.SetReadDeadline(time.Now().Add(30 * time.Second))
	io.Copy(io.Discard, conn)
	conn.Close()
}
