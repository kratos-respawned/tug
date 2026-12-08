package main

import (
	"fmt"
	"log"
	"strings"
)

type machinePorts struct{ *ports }

func (p machinePorts) Open(transport, address, port string) (int, bool) {
	id, answer := p.ask(strings.Join([]string{transport, macAddress(transport, address, port), port}, " "))
	if answer != "ok" {
		log.Printf("machine port %s %s %s: %s", transport, address, port, answer)
		return 0, false
	}
	return id, true
}

func (p machinePorts) Close(id int) {
	p.send(fmt.Sprintf("close %d\n", id))
}
