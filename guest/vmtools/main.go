// tug-guest runs in a Tug desktop VM. Each time the Tug VM helper starts or resumes the VM it sends the Mac's time,
// and the guest steps its clock, starts the clipboard agent again, and sets up the Mac's files, host.docker.internal and Rosetta.
package main

import (
	"bufio"
	"encoding/json"
	"log"
	"os"
	"time"

	"golang.org/x/sys/unix"

	"tug-guest/message"
)

const (
	version    = "1"
	helperPort = 1024
)

func main() {
	log.SetFlags(0)
	said := ""
	for {
		err := serve()
		if err == nil {
			said = ""
		} else if err.Error() != said {
			said = err.Error()
			log.Print(said)
		}
		time.Sleep(time.Second)
	}
}

func serve() error {
	helper, err := dialHelper()
	if err != nil {
		return err
	}
	defer helper.Close()
	if err := json.NewEncoder(helper).Encode(message.Hello{Version: version}); err != nil {
		return err
	}
	lines := bufio.NewScanner(helper)
	for lines.Scan() {
		var notice message.Notice
		if err := json.Unmarshal(lines.Bytes(), &notice); err != nil {
			return err
		}
		apply(notice)
	}
	return lines.Err()
}

func dialHelper() (*os.File, error) {
	fd, err := unix.Socket(unix.AF_VSOCK, unix.SOCK_STREAM|unix.SOCK_CLOEXEC, 0)
	if err != nil {
		return nil, err
	}
	if err := unix.Connect(fd, &unix.SockaddrVM{CID: unix.VMADDR_CID_HOST, Port: helperPort}); err != nil {
		unix.Close(fd)
		return nil, err
	}
	return os.NewFile(uintptr(fd), "helper"), nil
}

func apply(notice message.Notice) {
	report("clock", setClock(notice.Time))
	report("clipboard", startClipboardAgents())
	report("Mac home", mountHome(notice.Home))
	report("host.docker.internal", pointAtMac())
	report("Rosetta", registerRosetta())
}

func report(what string, err error) {
	if err != nil {
		log.Printf("%s: %v", what, err)
	}
}
