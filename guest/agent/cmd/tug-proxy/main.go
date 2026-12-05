package main

import (
	"fmt"
	"os"
	"strings"
	"syscall"
)

const (
	dockerProxy = "/usr/bin/docker-proxy"
	agentSocket = "/run/tug/ports.sock"
)

func main() {
	if message := openOnMac(os.Args[1:]); message != "" {
		parent := os.NewFile(3, "parent")
		fmt.Fprintf(parent, "1\n%s", message)
		os.Exit(1)
	}
	err := syscall.Exec(dockerProxy, append([]string{dockerProxy}, os.Args[1:]...), os.Environ())
	fmt.Fprintln(os.Stderr, "tug-proxy:", err)
	os.Exit(1)
}

func openOnMac(args []string) string {
	flags := map[string]string{}
	for i := 0; i+1 < len(args); i++ {
		if strings.HasPrefix(args[i], "-") {
			flags[args[i]] = args[i+1]
		}
	}
	connection, err := dialInheritable(agentSocket)
	if err != nil {
		fmt.Fprintln(os.Stderr, "tug-proxy: tug-agent unreachable:", err)
		return ""
	}
	request := fmt.Sprintf("%s %s %s\n", flags["-proto"], flags["-host-ip"], flags["-host-port"])
	if _, err := syscall.Write(connection, []byte(request)); err != nil {
		return ""
	}
	if answer := readLine(connection); answer != "ok" && answer != "" {
		return answer
	}
	return ""
}

// Not net.Dial, whose descriptor closes on exec: docker-proxy holds this connection, and the Mac closes the port when it ends.
func dialInheritable(path string) (int, error) {
	fd, err := syscall.Socket(syscall.AF_UNIX, syscall.SOCK_STREAM, 0)
	if err != nil {
		return -1, err
	}
	if err := syscall.Connect(fd, &syscall.SockaddrUnix{Name: path}); err != nil {
		syscall.Close(fd)
		return -1, err
	}
	return fd, nil
}

func readLine(fd int) string {
	var line []byte
	var one [1]byte
	for {
		n, err := syscall.Read(fd, one[:])
		if n <= 0 || err != nil || one[0] == '\n' {
			return string(line)
		}
		line = append(line, one[0])
	}
}
