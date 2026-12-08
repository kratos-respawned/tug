package gui

import (
	"log"
	"os"
	"os/exec"
	"sync"
	"time"

	"golang.org/x/sys/unix"

	"tug/vsock"
)

// One PulseAudio for every session. Its pipe sink writes 48 kHz 16 bit stereo while something plays and nothing
// once it suspends; the Mac reads that raw stream on soundPort (docs/window-protocol.md, "Changes").
// Sessions get SoundSockets, which holds the server's socket alone, at SoundFolder: the pipe stays out of their
// reach, or one could read what every other session plays.
const (
	SoundFolder  = "/run/tug/pulse"
	SoundSockets = SoundFolder + "/clients"
	soundPipe    = SoundFolder + "/mac"
	soundPort    = 1026
)

var (
	soundMutex sync.Mutex
	soundHost  *vsock.Conn
)

func relaySound() {
	if err := os.MkdirAll(SoundSockets, 0o755); err != nil {
		log.Print(err)
		return
	}
	if err := unix.Mkfifo(soundPipe, 0o600); err != nil && err != unix.EEXIST {
		log.Print(err)
		return
	}
	// Open for writing too, so the pipe never reads as ended while PulseAudio restarts.
	pipe, err := os.OpenFile(soundPipe, os.O_RDWR, 0)
	if err != nil {
		log.Print(err)
		return
	}
	listener, err := vsock.Listen(soundPort)
	if err != nil {
		log.Print(err)
		return
	}
	go keepPulseRunning()
	go acceptSoundHosts(listener)
	buffer := make([]byte, 16<<10)
	for {
		n, err := pipe.Read(buffer)
		if err != nil {
			log.Print(err)
			return
		}
		soundMutex.Lock()
		host := soundHost
		soundMutex.Unlock()
		if host == nil {
			continue
		}
		if _, err := host.Write(buffer[:n]); err != nil {
			soundMutex.Lock()
			if soundHost == host {
				soundHost = nil
			}
			soundMutex.Unlock()
			host.Close()
		}
	}
}

func acceptSoundHosts(listener *vsock.Listener) {
	for {
		conn, err := listener.Accept()
		if err != nil {
			continue
		}
		soundMutex.Lock()
		previous := soundHost
		soundHost = &conn
		soundMutex.Unlock()
		if previous != nil {
			go drainAndLeave(*previous)
		}
	}
}

func keepPulseRunning() {
	for {
		command := exec.Command("/usr/bin/pulseaudio", "--daemonize=no", "-n", "--file=/etc/tug/pulse.pa", "--exit-idle-time=-1",
			"--realtime=no", "--high-priority=no", "--use-pid-file=no", "--log-target=stderr", "--log-level=error")
		command.Stderr = os.Stderr
		if err := command.Run(); err != nil {
			log.Printf("pulseaudio: %v", err)
		}
		time.Sleep(time.Second)
	}
}
