package main

import (
	"bufio"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"os"
	"strconv"
	"strings"

	"golang.org/x/sys/unix"

	"tug/android"
	"tug/gui"
	"tug/machines"
	"tug/vsock"
)

const port = 1024

func main() {
	if os.Args[0] == android.MergingInit {
		android.BecomeInit(os.Args[1])
	}
	log.SetFlags(0)
	log.SetPrefix("tug-agent: ")
	keepStoppedContainersDown("/var/lib/docker/containers")
	services := startServices()
	published := newPorts()
	go published.listenForProxies()
	go keepHandingBack()
	machines.Begin(machinePorts{published})
	android.Begin(machinePorts{published})
	gui.Begin()
	listener, err := vsock.Listen(port)
	if err != nil {
		log.Fatal(err)
	}
	for {
		conn, err := listener.Accept()
		if err != nil {
			log.Print(err)
			continue
		}
		go serve(conn, services, published)
	}
}

func serve(conn vsock.Conn, services *services, published *ports) {
	defer conn.Close()
	input := bufio.NewReader(conn)
	for {
		line, err := input.ReadString('\n')
		words := strings.Fields(line)
		if err != nil || len(words) == 0 {
			return
		}
		switch {
		case words[0] == "docker" && len(words) == 2:
			target, err := dialDockerSession()
			if !session(input, conn, target, err, words[1]) {
				return
			}
		case words[0] == "connect" && len(words) == 5 && words[1] == "tcp":
			target, err := dialPortSession(words[2], words[3])
			if !session(input, conn, target, err, words[4]) {
				return
			}
		case words[0] == "connect" && len(words) == 4 && words[1] == "udp":
			relayDatagrams(input, conn, words[2], words[3])
			return
		case words[0] == "ports":
			published.serveHost(input, conn)
			return
		case words[0] == "changes":
			applyMacChanges(input)
			return
		case words[0] == "machine" && len(words) > 2 && words[1] == "shell":
			machines.Shell(strings.TrimSpace(strings.TrimPrefix(line, "machine shell")), input, conn)
			return
		case words[0] == "android" && len(words) > 2 && words[1] == "shell":
			android.Shell(strings.TrimSpace(strings.TrimPrefix(line, "android shell")), input, conn)
			return
		case words[0] == "android" && len(words) > 2 && words[1] == "push":
			text, err := android.Push(strings.TrimSpace(strings.TrimPrefix(line, "android push")))
			replyWith(conn, text, err)
			io.Copy(io.Discard, input)
			return
		case words[0] == "machine" && len(words) == 2 && words[1] == "watch":
			machines.Watch(conn)
			return
		case words[0] == "gui" && len(words) == 2 && words[1] == "watch":
			gui.Watch(conn)
			return
		case words[0] == "gui" && len(words) == 2 && words[1] == "apps":
			gui.WatchApps(conn)
			return
		case words[0] == "gui" && len(words) > 2 && words[1] == "run":
			text, err := runGUI(strings.TrimSpace(strings.TrimPrefix(line, "gui run")))
			replyWith(conn, text, err)
			io.Copy(io.Discard, input)
			return
		default:
			answer(conn, words, services)
			// libkrun spins a core for 5 s on a connection the guest closed first, so the host hangs up.
			io.Copy(io.Discard, input)
			if words[0] == "halt" {
				powerOff()
			}
			return
		}
	}
}

func answer(conn vsock.Conn, words []string, services *services) {
	switch {
	case words[0] == "time" && len(words) == 2:
		reply(conn, setTime(words[1]))
	case words[0] == "clock" && len(words) == 4:
		changed, err := changeClocks(words[1], words[2], words[3])
		replyWith(conn, changed, err)
	case words[0] == "status":
		report, err := status()
		replyWith(conn, report, err)
	case words[0] == "links" && len(words) == 3:
		linksTo(words[1], words[2])
		reply(conn, nil)
	case words[0] == "watch":
		watchRunning(conn)
	case words[0] == "machine" && len(words) > 1:
		text, err := machines.Answer(words[1:])
		replyWith(conn, text, err)
	case words[0] == "android" && len(words) > 1:
		text, err := android.Answer(words[1:])
		replyWith(conn, text, err)
	case words[0] == "gui" && len(words) == 2 && words[1] == "list":
		text, err := json.Marshal(gui.List())
		replyWith(conn, string(text), err)
	case words[0] == "gui" && len(words) == 3 && words[1] == "wait":
		reply(conn, gui.WaitForWindow(words[2]))
	case words[0] == "gui" && len(words) == 3 && words[1] == "stop":
		reply(conn, gui.Stop(words[2], "stopped"))
	case words[0] == "gui" && len(words) == 4 && words[1] == "icon":
		kind, data, err := gui.Icon(words[2], words[3])
		replyWith(conn, kind+" "+base64.StdEncoding.EncodeToString(data), err)
	case words[0] == "halt":
		prepareHalt(services)
		reply(conn, nil)
	default:
		replyWith(conn, "", fmt.Errorf("unknown request %q", strings.Join(words, " ")))
	}
}

func runGUI(request string) (string, error) {
	var asked gui.Request
	if err := json.Unmarshal([]byte(request), &asked); err != nil {
		return "", err
	}
	session, err := gui.Run(asked)
	if err != nil {
		return "", err
	}
	text, err := json.Marshal(session)
	return string(text), err
}

func reply(conn vsock.Conn, err error) {
	replyWith(conn, "ok", err)
}

func replyWith(conn vsock.Conn, text string, err error) {
	if err != nil {
		text = "error: " + err.Error()
	}
	writeFrame(conn, []byte(text))
}

func setTime(nanoseconds string) error {
	value, err := strconv.ParseInt(nanoseconds, 10, 64)
	if err != nil {
		return err
	}
	spec := unix.NsecToTimespec(value)
	return unix.ClockSettime(unix.CLOCK_REALTIME, &spec)
}
