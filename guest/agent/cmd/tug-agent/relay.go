package main

import (
	"bufio"
	"encoding/binary"
	"io"
	"log"
	"net"
	"time"

	"tug/vsock"
)

const dockerSocket = "/var/run/docker.sock"

// Frames, because libkrun turns a half close from the host into a reset; reused, because libkrun keeps each closed vsock for 5 s.
type halfCloser interface {
	net.Conn
	CloseWrite() error
}

func dialDockerSession() (halfCloser, error) {
	conn, err := dialDocker()
	if err != nil {
		return nil, err
	}
	return conn.(*net.UnixConn), nil
}

// Docker binds a published port on 127.0.0.1 or on every address, so loopback always reaches it.
func dialPortSession(address, port string) (halfCloser, error) {
	conn, err := net.Dial("tcp", net.JoinHostPort(loopbackFor(address), port))
	if err != nil {
		return nil, err
	}
	return conn.(*net.TCPConn), nil
}

func loopbackFor(address string) string {
	if ip := net.ParseIP(address); ip != nil && ip.To4() == nil {
		return "::1"
	}
	return "127.0.0.1"
}

func session(fromHost *bufio.Reader, host vsock.Conn, target halfCloser, dialErr error) bool {
	if dialErr != nil {
		log.Print(dialErr)
		if writeFrame(host, nil) != nil {
			return false
		}
		return copyFrames(io.Discard, fromHost) == nil
	}
	toHost := make(chan bool)
	go func() {
		toHost <- copyToFrames(host, target)
	}()
	fromHostEnded := copyFrames(target, fromHost) == nil
	if fromHostEnded {
		target.CloseWrite()
	} else {
		target.Close()
	}
	toHostEnded := <-toHost
	target.Close()
	return fromHostEnded && toHostEnded
}

func copyFrames(to io.Writer, from io.Reader) error {
	var header [4]byte
	var data []byte
	for {
		if _, err := io.ReadFull(from, header[:]); err != nil {
			return err
		}
		length := int(binary.BigEndian.Uint32(header[:]))
		if length == 0 {
			return nil
		}
		if cap(data) < length {
			data = make([]byte, length)
		}
		if _, err := io.ReadFull(from, data[:length]); err != nil {
			return err
		}
		if _, err := to.Write(data[:length]); err != nil {
			to = io.Discard
		}
	}
}

func copyToFrames(host io.Writer, from io.Reader) bool {
	buffer := make([]byte, 4+256<<10)
	for {
		n, err := from.Read(buffer[4:])
		if n > 0 {
			binary.BigEndian.PutUint32(buffer, uint32(n))
			if _, err := host.Write(buffer[:4+n]); err != nil {
				return false
			}
		}
		if err != nil {
			return writeFrame(host, nil) == nil
		}
	}
}

func writeFrame(host io.Writer, data []byte) error {
	frame := make([]byte, 4+len(data))
	binary.BigEndian.PutUint32(frame, uint32(len(data)))
	copy(frame[4:], data)
	_, err := host.Write(frame)
	return err
}

func relayDatagrams(fromHost *bufio.Reader, host vsock.Conn, address, port string) {
	conn, err := net.Dial("udp", net.JoinHostPort(loopbackFor(address), port))
	if err != nil {
		log.Print(err)
		return
	}
	defer conn.Close()
	go func() {
		datagram := make([]byte, 65536)
		for {
			n, err := conn.Read(datagram)
			if err != nil || writeFrame(host, datagram[:n]) != nil {
				return
			}
		}
	}()
	var header [4]byte
	datagram := make([]byte, 65536)
	for {
		if _, err := io.ReadFull(fromHost, header[:]); err != nil {
			return
		}
		length := binary.BigEndian.Uint32(header[:])
		if length > uint32(len(datagram)) {
			return
		}
		if _, err := io.ReadFull(fromHost, datagram[:length]); err != nil {
			return
		}
		conn.Write(datagram[:length])
	}
}

func dialDocker() (net.Conn, error) {
	deadline := time.Now().Add(60 * time.Second)
	for {
		conn, err := net.Dial("unix", dockerSocket)
		if err == nil || time.Now().After(deadline) {
			return conn, err
		}
		time.Sleep(20 * time.Millisecond)
	}
}
