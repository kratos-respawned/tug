package machines

import (
	"bufio"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"syscall"

	"golang.org/x/sys/unix"

	"tug/gui"
)

// Frames both ways: a 4 byte big-endian length, then a kind byte and the data.
const (
	input       = 'i'
	inputEnded  = 'e'
	windowSize  = 's'
	output      = 'o'
	errorOutput = '2'
	exitStatus  = 'x'
	failure     = 'f'
)

type ShellRequest struct {
	Name      string   `json:"name"`
	Command   []string `json:"command"`
	Directory string   `json:"directory"`
	Terminal  bool     `json:"terminal"`
	Columns   uint16   `json:"columns"`
	Rows      uint16   `json:"rows"`
	Term      string   `json:"term"`
}

type frames struct {
	mutex sync.Mutex
	host  io.Writer
}

func (f *frames) send(kind byte, data []byte) error {
	frame := make([]byte, 5+len(data))
	binary.BigEndian.PutUint32(frame, uint32(1+len(data)))
	frame[4] = kind
	copy(frame[5:], data)
	f.mutex.Lock()
	defer f.mutex.Unlock()
	_, err := f.host.Write(frame)
	return err
}

// tugd hangs up after the exit status, because libkrun spins a core on a connection the guest closes first.
func Shell(request string, fromHost *bufio.Reader, host io.Writer) {
	RelayShell(request, fromHost, host, machineShell)
}

// RelayShell runs the command prepare makes for a shell request, with its input, output and exit status in frames,
// and calls prepare's done once the command has ended.
func RelayShell(request string, fromHost *bufio.Reader, host io.Writer, prepare func(ShellRequest) (*exec.Cmd, func(), error)) {
	toHost := &frames{host: host}
	status, hungUp, err := runShell(request, fromHost, toHost, prepare)
	if err != nil {
		toHost.send(failure, []byte(err.Error()))
		io.Copy(io.Discard, fromHost)
		return
	}
	toHost.send(exitStatus, binary.BigEndian.AppendUint32(nil, uint32(status)))
	<-hungUp
}

func runShell(request string, fromHost *bufio.Reader, toHost *frames, prepare func(ShellRequest) (*exec.Cmd, func(), error)) (int, <-chan struct{}, error) {
	var asked ShellRequest
	if err := json.Unmarshal([]byte(request), &asked); err != nil {
		return 0, nil, err
	}
	command, done, err := prepare(asked)
	if err != nil {
		return 0, nil, err
	}
	defer done()
	if asked.Terminal {
		return runInTerminal(command, asked, fromHost, toHost)
	}
	return runWithPipes(command, fromHost, toHost)
}

func machineShell(asked ShellRequest) (*exec.Cmd, func(), error) {
	machine, err := load(asked.Name)
	if err != nil {
		return nil, nil, err
	}
	lifecycle.Lock()
	err = start(asked.Name)
	lifecycle.Unlock()
	if err != nil {
		return nil, nil, err
	}
	account, err := lookUp(machine)
	if err != nil {
		return nil, nil, err
	}
	args := asked.Command
	if len(args) == 0 {
		args = []string{account.shell, "-l"}
	}
	term := asked.Term
	if term == "" {
		term = "xterm-256color"
	}
	env := append(append([]string{"TERM=" + term}, account.runtimeDir(machine.Name)...), gui.Env(0, false, 1)...)
	spec := account.process(machine, args, asked.Directory, env)
	spec.Terminal = asked.Terminal
	specFile, err := writeProcess(spec)
	if err != nil {
		return nil, nil, err
	}
	command := exec.Command(runc, "--root", runcRoot, "exec", "--process", specFile, machine.Name)
	return command, func() { os.Remove(specFile) }, nil
}

func runInTerminal(command *exec.Cmd, asked ShellRequest, fromHost *bufio.Reader, toHost *frames) (int, <-chan struct{}, error) {
	terminal, peer, err := openTerminal()
	if err != nil {
		return 0, nil, err
	}
	defer terminal.Close()
	unix.IoctlSetWinsize(int(terminal.Fd()), unix.TIOCSWINSZ, &unix.Winsize{Col: asked.Columns, Row: asked.Rows})
	command.Stdin, command.Stdout, command.Stderr = peer, peer, peer
	command.SysProcAttr = &syscall.SysProcAttr{Setsid: true, Setctty: true}
	err = command.Start()
	peer.Close()
	if err != nil {
		return 0, nil, err
	}
	hungUp := readFrames(fromHost, terminal, nil, func(columns, rows uint16) {
		unix.IoctlSetWinsize(int(terminal.Fd()), unix.TIOCSWINSZ, &unix.Winsize{Col: columns, Row: rows})
	})
	// Reading the terminal fails with EIO once the last process holding it has ended.
	copyToFrames(toHost, output, terminal)
	return exitCode(command.Wait()), hungUp, nil
}

func runWithPipes(command *exec.Cmd, fromHost *bufio.Reader, toHost *frames) (int, <-chan struct{}, error) {
	stdin, err := command.StdinPipe()
	if err != nil {
		return 0, nil, err
	}
	stdout, err := command.StdoutPipe()
	if err != nil {
		return 0, nil, err
	}
	stderr, err := command.StderrPipe()
	if err != nil {
		return 0, nil, err
	}
	if err := command.Start(); err != nil {
		return 0, nil, err
	}
	hungUp := readFrames(fromHost, stdin, stdin, nil)
	var copying sync.WaitGroup
	copying.Go(func() { copyToFrames(toHost, output, stdout) })
	copying.Go(func() { copyToFrames(toHost, errorOutput, stderr) })
	copying.Wait()
	return exitCode(command.Wait()), hungUp, nil
}

// Closed when the host hangs up, which it does after the exit status.
func readFrames(fromHost *bufio.Reader, to io.Writer, ended io.Closer, resize func(columns, rows uint16)) <-chan struct{} {
	hungUp := make(chan struct{})
	go func() {
		defer close(hungUp)
		relayFrames(fromHost, to, ended, resize)
	}()
	return hungUp
}

func relayFrames(fromHost *bufio.Reader, to io.Writer, ended io.Closer, resize func(columns, rows uint16)) {
	var header [5]byte
	data := make([]byte, 64<<10)
	for {
		if _, err := io.ReadFull(fromHost, header[:]); err != nil {
			return
		}
		length := int(binary.BigEndian.Uint32(header[:4])) - 1
		if length < 0 || length > len(data) {
			return
		}
		if _, err := io.ReadFull(fromHost, data[:length]); err != nil {
			return
		}
		switch header[4] {
		case input:
			to.Write(data[:length])
		case inputEnded:
			if ended != nil {
				ended.Close()
			}
		case windowSize:
			if resize != nil && length == 4 {
				resize(binary.BigEndian.Uint16(data), binary.BigEndian.Uint16(data[2:]))
			}
		}
	}
}

func copyToFrames(toHost *frames, kind byte, from io.Reader) {
	buffer := make([]byte, 32<<10)
	for {
		n, err := from.Read(buffer)
		if n > 0 && toHost.send(kind, buffer[:n]) != nil {
			return
		}
		if err != nil {
			return
		}
	}
}

func exitCode(err error) int {
	var exited *exec.ExitError
	if !errors.As(err, &exited) {
		return 0
	}
	if status, ok := exited.Sys().(syscall.WaitStatus); ok && status.Signaled() {
		return 128 + int(status.Signal())
	}
	return exited.ExitCode()
}

func openTerminal() (*os.File, *os.File, error) {
	terminal, err := os.OpenFile("/dev/ptmx", os.O_RDWR|unix.O_NOCTTY|unix.O_CLOEXEC, 0)
	if err != nil {
		return nil, nil, err
	}
	if err := unix.IoctlSetPointerInt(int(terminal.Fd()), unix.TIOCSPTLCK, 0); err != nil {
		terminal.Close()
		return nil, nil, err
	}
	number, err := unix.IoctlGetUint32(int(terminal.Fd()), unix.TIOCGPTN)
	if err != nil {
		terminal.Close()
		return nil, nil, err
	}
	peer, err := os.OpenFile("/dev/pts/"+strconv.Itoa(int(number)), os.O_RDWR|unix.O_NOCTTY|unix.O_CLOEXEC, 0)
	if err != nil {
		terminal.Close()
		return nil, nil, err
	}
	return terminal, peer, nil
}

// process is a program of the user's: in their home, or in the directory asked for when it is under /Users.
// No effective capabilities: runc would otherwise give it the machine's whole set.
func (a account) process(machine Machine, args []string, directory string, env []string) process {
	cwd := a.home
	if strings.HasPrefix(directory, "/Users/") {
		if info, err := os.Stat(directory); err == nil && info.IsDir() {
			cwd = directory
		}
	}
	return process{
		User: user{UID: a.uid, GID: a.gid, AdditionalGids: a.groups},
		Args: args,
		Env: append([]string{searchPath, "HOME=" + a.home, "USER=" + machine.User, "LOGNAME=" + machine.User,
			"SHELL=" + a.shell, "LANG=C.UTF-8"}, env...),
		Cwd:          cwd,
		Capabilities: capabilities{Bounding: machineCapabilities, Effective: []string{}, Permitted: []string{}},
	}
}

// The user's runtime folder, which systemd makes only for a login; GTK does not use Wayland without one.
func (a account) runtimeDir(machine string) []string {
	folder := fmt.Sprintf("/run/user/%d", a.uid)
	ensure := exec.Command(runc, "--root", runcRoot, "exec", "--user", "0:0", machine,
		"install", "-d", "-m", "700", "-o", strconv.Itoa(a.uid), "-g", strconv.Itoa(a.gid), folder)
	if ensure.Run() != nil {
		return nil
	}
	return []string{"XDG_RUNTIME_DIR=" + folder}
}

func writeProcess(spec process) (string, error) {
	file, err := os.CreateTemp(runcRoot, "exec-*.json")
	if err != nil {
		return "", err
	}
	defer file.Close()
	return file.Name(), json.NewEncoder(file).Encode(spec)
}

type account struct {
	uid, gid    int
	home, shell string
	groups      []int
}

// From the machine's own files, since its users are not the VM's.
func lookUp(machine Machine) (account, error) {
	etc := filepath.Join(directory(machine.Name), "rootfs/etc")
	var found account
	passwd, err := os.ReadFile(filepath.Join(etc, "passwd"))
	if err != nil {
		return found, err
	}
	for _, line := range strings.Split(string(passwd), "\n") {
		fields := strings.Split(line, ":")
		if len(fields) == 7 && fields[0] == machine.User {
			found.uid, _ = strconv.Atoi(fields[2])
			found.gid, _ = strconv.Atoi(fields[3])
			found.home, found.shell = fields[5], fields[6]
			break
		}
	}
	if found.home == "" {
		return found, fmt.Errorf("%s has no user %s", machine.Name, machine.User)
	}
	group, _ := os.ReadFile(filepath.Join(etc, "group"))
	for _, line := range strings.Split(string(group), "\n") {
		fields := strings.Split(line, ":")
		if len(fields) != 4 {
			continue
		}
		for _, member := range strings.Split(fields[3], ",") {
			if id, err := strconv.Atoi(fields[2]); err == nil && member == machine.User && id != found.gid {
				found.groups = append(found.groups, id)
			}
		}
	}
	return found, nil
}
