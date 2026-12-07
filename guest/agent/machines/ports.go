package machines

import (
	"encoding/binary"
	"io/fs"
	"net/netip"
	"path/filepath"
	"strconv"
	"syscall"
	"time"

	"golang.org/x/sys/unix"
)

// Forwards opens a port on the Mac's localhost that leads to the same port in the VM, through the path
// Docker's published ports take.
type Forwards interface {
	Open(transport, address, port string) (id int, ok bool)
	Close(id int)
}

type listener struct {
	transport string
	address   netip.Addr
	port      uint16
}

// Signalled when a machine starts, so the port loop sleeps while none runs.
var machineStarted = make(chan struct{}, 1)

// A machine shares the VM's network, so its servers listen in the VM. Once a second while a machine runs,
// the listening sockets created by its processes, told apart by their cgroup, get a port on the Mac.
func forwardPorts(forwards Forwards) {
	forwarded := map[listener]int{}
	for {
		owned := machineCgroups()
		if len(owned) == 0 && len(forwarded) == 0 {
			<-machineStarted
			continue
		}
		found := map[listener]bool{}
		for _, socket := range listeningSockets() {
			if owned[socket.cgroup] {
				for _, each := range socket.listeners() {
					found[each] = true
				}
			}
		}
		for each, id := range forwarded {
			if !found[each] {
				if id != 0 {
					forwards.Close(id)
				}
				delete(forwarded, each)
			}
		}
		for each := range found {
			if _, known := forwarded[each]; !known {
				// A port the Mac refused, because something there holds it, is not asked for again while it listens.
				id, _ := forwards.Open(each.transport, each.address.String(), strconv.Itoa(int(each.port)))
				forwarded[each] = id
			}
		}
		time.Sleep(time.Second)
	}
}

func machineCgroups() map[uint64]bool {
	state.Lock()
	names := make([]string, 0, len(running))
	for name := range running {
		names = append(names, name)
	}
	state.Unlock()
	owned := map[uint64]bool{}
	for _, name := range names {
		filepath.WalkDir(cgroupOf(name), func(path string, entry fs.DirEntry, err error) error {
			if err == nil && entry.IsDir() {
				var stat unix.Stat_t
				if unix.Stat(path, &stat) == nil {
					owned[stat.Ino] = true
				}
			}
			return nil
		})
	}
	return owned
}

type socket struct {
	transport string
	address   netip.Addr
	port      uint16
	cgroup    uint64
	v6Only    bool
}

// Only wildcard and loopback addresses: those are the ones the Mac's localhost can stand for. A dual
// stack socket on :: serves both.
func (s socket) listeners() []listener {
	switch {
	case s.address.IsUnspecified() && s.address.Is6() && !s.v6Only:
		return []listener{{s.transport, s.address, s.port}, {s.transport, netip.IPv4Unspecified(), s.port}}
	case s.address.IsUnspecified() || s.address.IsLoopback():
		return []listener{{s.transport, s.address, s.port}}
	}
	return nil
}

const (
	tcpListen      = 10
	udpUnconnected = 7
	// From linux/inet_diag.h.
	attributeV6Only = 11
	attributeCgroup = 21
)

func listeningSockets() []socket {
	var sockets []socket
	for _, family := range []uint8{unix.AF_INET, unix.AF_INET6} {
		sockets = append(sockets, dump(family, unix.IPPROTO_TCP, tcpListen, "tcp")...)
		sockets = append(sockets, dump(family, unix.IPPROTO_UDP, udpUnconnected, "udp")...)
	}
	return sockets
}

// One sock_diag request: struct inet_diag_req_v2 with the socket states wanted, answered with a struct
// inet_diag_msg and its attributes per socket.
func dump(family, protocol uint8, wanted int, transport string) []socket {
	fd, err := unix.Socket(unix.AF_NETLINK, unix.SOCK_DGRAM|unix.SOCK_CLOEXEC, unix.NETLINK_SOCK_DIAG)
	if err != nil {
		return nil
	}
	defer unix.Close(fd)
	request := make([]byte, unix.NLMSG_HDRLEN+56)
	binary.NativeEndian.PutUint32(request[0:], uint32(len(request)))
	binary.NativeEndian.PutUint16(request[4:], unix.SOCK_DIAG_BY_FAMILY)
	binary.NativeEndian.PutUint16(request[6:], unix.NLM_F_REQUEST|unix.NLM_F_DUMP)
	request[16], request[17] = family, protocol
	binary.NativeEndian.PutUint32(request[20:], 1<<wanted)
	if err := unix.Sendto(fd, request, 0, &unix.SockaddrNetlink{Family: unix.AF_NETLINK}); err != nil {
		return nil
	}
	var sockets []socket
	buffer := make([]byte, 64<<10)
	for {
		n, _, err := unix.Recvfrom(fd, buffer, 0)
		if err != nil {
			return sockets
		}
		messages, err := syscall.ParseNetlinkMessage(buffer[:n])
		if err != nil {
			return sockets
		}
		for _, message := range messages {
			if message.Header.Type == unix.NLMSG_DONE || message.Header.Type == unix.NLMSG_ERROR {
				return sockets
			}
			if found, ok := parse(message.Data, transport); ok {
				sockets = append(sockets, found)
			}
		}
	}
}

func parse(data []byte, transport string) (socket, bool) {
	const header = 72
	if len(data) < header {
		return socket{}, false
	}
	found := socket{transport: transport, port: binary.BigEndian.Uint16(data[4:])}
	if data[0] == unix.AF_INET {
		found.address = netip.AddrFrom4([4]byte(data[8:12]))
	} else {
		found.address = netip.AddrFrom16([16]byte(data[8:24]))
	}
	for attributes := data[header:]; len(attributes) >= 4; {
		length := int(binary.NativeEndian.Uint16(attributes))
		if length < 4 || length > len(attributes) {
			break
		}
		value := attributes[4:length]
		switch binary.NativeEndian.Uint16(attributes[2:]) {
		case attributeCgroup:
			if len(value) == 8 {
				found.cgroup = binary.NativeEndian.Uint64(value)
			}
		case attributeV6Only:
			found.v6Only = len(value) == 1 && value[0] == 1
		}
		attributes = attributes[min((length+3)&^3, len(attributes)):]
	}
	return found, true
}
