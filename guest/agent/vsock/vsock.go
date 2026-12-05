package vsock

import (
	"os"

	"golang.org/x/sys/unix"
)

type Listener struct{ file *os.File }

type Conn struct{ *os.File }

func Listen(port uint32) (*Listener, error) {
	fd, err := unix.Socket(unix.AF_VSOCK, unix.SOCK_STREAM|unix.SOCK_NONBLOCK|unix.SOCK_CLOEXEC, 0)
	if err != nil {
		return nil, err
	}
	if err := unix.Bind(fd, &unix.SockaddrVM{CID: unix.VMADDR_CID_ANY, Port: port}); err != nil {
		unix.Close(fd)
		return nil, err
	}
	if err := unix.Listen(fd, 128); err != nil {
		unix.Close(fd)
		return nil, err
	}
	return &Listener{os.NewFile(uintptr(fd), "vsock listener")}, nil
}

func (l *Listener) Accept() (Conn, error) {
	raw, err := l.file.SyscallConn()
	if err != nil {
		return Conn{}, err
	}
	accepted := -1
	var acceptErr error
	err = raw.Read(func(fd uintptr) bool {
		accepted, _, acceptErr = unix.Accept4(int(fd), unix.SOCK_NONBLOCK|unix.SOCK_CLOEXEC)
		return acceptErr != unix.EAGAIN
	})
	if err == nil {
		err = acceptErr
	}
	if err != nil {
		return Conn{}, err
	}
	return Conn{os.NewFile(uintptr(accepted), "vsock")}, nil
}

func (c Conn) CloseWrite() error {
	raw, err := c.SyscallConn()
	if err != nil {
		return err
	}
	return raw.Control(func(fd uintptr) { err = unix.Shutdown(int(fd), unix.SHUT_WR) })
}
