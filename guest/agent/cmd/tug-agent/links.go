package main

import (
	"net"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"time"

	"golang.org/x/sys/unix"
)

// A relayed connection that has moved this much gets a link: its own TCP connection to tugd over the VM
// network, about four times as fast as vsock. Short ones stay on vsock, which answers sooner.
// The VM dials, because macOS lets a launchd agent accept from the VM network but not connect to it.
const linkAfter = 1 << 20

var mac atomic.Pointer[string]

func linksTo(address, key string) {
	hello := address + " " + key
	mac.Store(&hello)
}

type link struct {
	id     string
	moved  atomic.Int64
	asked  sync.Once
	mutex  sync.Mutex
	conn   *net.TCPConn
	closed bool
}

func (l *link) count(bytes int) {
	if l.moved.Add(int64(bytes)) >= linkAfter {
		l.asked.Do(func() { go l.dial() })
	}
}

func (l *link) dial() {
	hello := mac.Load()
	if hello == nil || l.id == "" {
		return
	}
	address, key, _ := strings.Cut(*hello, " ")
	conn, err := outgoing.Dial("tcp", address)
	if err != nil {
		return
	}
	l.mutex.Lock()
	defer l.mutex.Unlock()
	if l.closed {
		conn.Close()
		return
	}
	conn.Write([]byte(key + " " + l.id + "\n"))
	l.conn = conn.(*net.TCPConn)
}

func (l *link) ready() *net.TCPConn {
	l.mutex.Lock()
	defer l.mutex.Unlock()
	return l.conn
}

func (l *link) close() {
	l.mutex.Lock()
	defer l.mutex.Unlock()
	l.closed = true
	if l.conn != nil {
		l.conn.Close()
	}
}

// dockerd cannot publish a port that an outgoing connection of the VM holds, or held in the last minute, unless both allow reuse.
var outgoing = net.Dialer{Timeout: 5 * time.Second, Control: func(_, _ string, socket syscall.RawConn) error {
	return socket.Control(func(descriptor uintptr) {
		unix.SetsockoptInt(int(descriptor), unix.SOL_SOCKET, unix.SO_REUSEADDR, 1)
	})
}}
