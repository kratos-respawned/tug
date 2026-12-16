package android

import (
	"net"
	"strconv"
	"testing"
)

type macPorts struct {
	taken  map[string]bool
	opened []string
}

func (m *macPorts) Open(transport, address, port string) (int, bool) {
	if m.taken[port] {
		return 0, false
	}
	m.opened = append(m.opened, port)
	return len(m.opened), true
}

func (m *macPorts) Close(int) {}

func TestAdbStepsPastAPortAnotherTugHolds(t *testing.T) {
	useHome(t)
	saved := forwards
	t.Cleanup(func() { forwards = saved })
	phone := Instance{Name: "phone", Slot: 7}
	first, second := phone.AdbPort(), phone.AdbPort()+adbPortStep
	mac := &macPorts{taken: map[string]bool{strconv.Itoa(first): true}}
	forwards = mac
	found := &running{pid: 4242, published: make(chan struct{})}
	state.Lock()
	instances[phone.Name] = found
	state.Unlock()
	t.Cleanup(func() {
		state.Lock()
		delete(instances, phone.Name)
		state.Unlock()
		if found.adb != nil {
			found.adb.Close()
		}
	})

	publishAdb(phone, found)

	if port := publishedAdbPort(phone.Name); port != second {
		t.Fatalf("adb port %d, want %d past the taken %d", port, second, first)
	}
	if len(mac.opened) != 1 || mac.opened[0] != strconv.Itoa(second) {
		t.Errorf("asked the Mac for %v", mac.opened)
	}
	if listener, err := net.Listen("tcp", "127.0.0.1:"+strconv.Itoa(first)); err != nil {
		t.Errorf("the refused port is still held in the VM: %v", err)
	} else {
		listener.Close()
	}
}
