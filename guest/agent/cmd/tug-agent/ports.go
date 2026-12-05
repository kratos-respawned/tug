package main

import (
	"bufio"
	"fmt"
	"log"
	"net"
	"os"
	"strings"
	"sync"
	"time"

	"tug/vsock"
)

// Requests travel on one long lived host connection, because libkrun spins on a vsock connection the guest closes first.
const portsSocket = "/run/tug/ports.sock"

type ports struct {
	mutex   sync.Mutex
	host    vsock.Conn
	ready   chan struct{}
	nextID  int
	answers map[int]chan string
}

func newPorts() *ports {
	return &ports{ready: make(chan struct{}), answers: map[int]chan string{}}
}

func (p *ports) serveHost(input *bufio.Reader, host vsock.Conn) {
	p.mutex.Lock()
	select {
	case <-p.ready:
	default:
		close(p.ready)
	}
	p.host = host
	p.mutex.Unlock()
	for {
		line, err := input.ReadString('\n')
		if err != nil {
			return
		}
		var id int
		var answer string
		if _, err := fmt.Sscanf(line, "%d", &id); err != nil {
			continue
		}
		answer = strings.TrimSpace(strings.TrimPrefix(line, fmt.Sprint(id)))
		p.mutex.Lock()
		waiting := p.answers[id]
		delete(p.answers, id)
		p.mutex.Unlock()
		if waiting != nil {
			waiting <- answer
		}
	}
}

func (p *ports) listenForProxies() {
	os.MkdirAll("/run/tug", 0o700)
	os.Remove(portsSocket)
	listener, err := net.Listen("unix", portsSocket)
	if err != nil {
		log.Print(err)
		return
	}
	for {
		proxy, err := listener.Accept()
		if err != nil {
			continue
		}
		go p.serveProxy(proxy)
	}
}

func (p *ports) serveProxy(proxy net.Conn) {
	defer proxy.Close()
	request, err := bufio.NewReader(proxy).ReadString('\n')
	if err != nil {
		return
	}
	words := strings.Fields(request)
	if len(words) == 3 {
		words[1] = macAddress(words[0], words[1], words[2])
	}
	id, answer := p.ask(strings.Join(words, " "))
	fmt.Fprintln(proxy, answer)
	if answer != "ok" {
		return
	}
	proxy.Read(make([]byte, 1))
	p.send(fmt.Sprintf("close %d\n", id))
}

// dockerd can start containers with a restart policy a moment before tugd connects.
func (p *ports) ask(request string) (int, string) {
	select {
	case <-p.ready:
	case <-time.After(10 * time.Second):
		return 0, "tugd did not connect"
	}
	answer := make(chan string, 1)
	p.mutex.Lock()
	p.nextID++
	id := p.nextID
	p.answers[id] = answer
	p.mutex.Unlock()
	if !p.send(fmt.Sprintf("open %d %s\n", id, request)) {
		return id, "tugd is not answering"
	}
	return id, <-answer
}

func (p *ports) send(line string) bool {
	p.mutex.Lock()
	defer p.mutex.Unlock()
	_, err := p.host.Write([]byte(line))
	return err == nil
}
