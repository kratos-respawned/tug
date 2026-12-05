package main

import (
	"log"
	"os"
	"os/exec"
	"sync"
	"syscall"
	"time"
)

type services struct {
	containerd, dockerd *service
}

type service struct {
	name     string
	args     []string
	mutex    sync.Mutex
	process  *os.Process
	stopping bool
	exited   chan struct{}
}

func startServices() *services {
	all := &services{
		containerd: &service{name: "containerd"},
		dockerd: &service{name: "dockerd", args: []string{"-H", "unix://" + dockerSocket,
			"--containerd", "/run/containerd/containerd.sock", "--firewall-backend", "nftables"}},
	}
	go all.containerd.keepRunning()
	go all.dockerd.keepRunning()
	return all
}

func (s *services) stop() {
	s.dockerd.stop(30 * time.Second)
	s.containerd.stop(10 * time.Second)
}

func (s *service) keepRunning() {
	logFile, err := os.OpenFile("/var/log/"+s.name+".log", os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o644)
	if err != nil {
		log.Print(err)
		logFile = os.Stderr
	}
	for {
		s.mutex.Lock()
		if s.stopping {
			s.mutex.Unlock()
			return
		}
		command := exec.Command("/usr/bin/"+s.name, s.args...)
		command.Stdout, command.Stderr = logFile, logFile
		err := command.Start()
		if err == nil {
			s.process = command.Process
			s.exited = make(chan struct{})
		}
		s.mutex.Unlock()
		if err != nil {
			log.Printf("%s: %v", s.name, err)
		} else {
			err = command.Wait()
			close(s.exited)
			log.Printf("%s exited: %v", s.name, err)
		}
		time.Sleep(time.Second)
	}
}

func (s *service) stop(patience time.Duration) {
	s.mutex.Lock()
	s.stopping = true
	process, exited := s.process, s.exited
	s.mutex.Unlock()
	if process == nil {
		return
	}
	process.Signal(syscall.SIGTERM)
	select {
	case <-exited:
	case <-time.After(patience):
		process.Kill()
		<-exited
	}
}
