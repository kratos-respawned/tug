// Package hostchange tells the guest kernel that paths on the Mac share changed, through
// FUSE_IOC_HOST_CHANGE from guest/kernel/patches/fuse-report-host-changes.patch.
package hostchange

import (
	"runtime"
	"strings"
	"unsafe"

	"golang.org/x/sys/unix"
)

const Share = "/Users"

// The kernel's FUSE_HOST_CHANGE_* flags. tugd sends the other three as they are.
const (
	snapshot = 1 << 0
	MovedTo  = 1 << 2
)

// _IOWR(229, 64, struct fuse_host_change)
const request = 3<<30 | 80<<16 | 229<<8 | 64

// What the guest had cached for a path before a change; the kernel fills it in and reads it back.
type Cached [64]byte

type change struct {
	path   uint64
	flags  uint32
	cookie uint32
	cached Cached
}

// Snapshot drops what the guest cached for a Mac path and returns it, without telling any watcher.
func Snapshot(share int, macPath string) Cached {
	arg := change{flags: snapshot}
	call(share, macPath, &arg)
	return arg.cached
}

// Report tells watchers how macPath differs from what was cached. It returns the cookie that pairs a
// move, and whether a watcher was just told about a new folder.
func Report(share int, macPath string, flags uint32, cached Cached, cookie uint32) (uint32, bool, error) {
	arg := change{flags: flags, cookie: cookie, cached: cached}
	result, err := call(share, macPath, &arg)
	return arg.cookie, result == 1, err
}

// Refresh drops what the guest cached for every folder on the way to macPath, so the next lookup asks the Mac.
func Refresh(share int, macPath string) {
	if !strings.HasPrefix(macPath, Share+"/") {
		return
	}
	for end := len(Share) + 1; end <= len(macPath); end++ {
		if end == len(macPath) || macPath[end] == '/' {
			Snapshot(share, macPath[:end])
		}
	}
}

func call(share int, macPath string, arg *change) (uintptr, error) {
	relative, inShare := strings.CutPrefix(macPath, Share+"/")
	if !inShare {
		return 0, unix.ENOENT
	}
	name := append([]byte(relative), 0)
	arg.path = uint64(uintptr(unsafe.Pointer(&name[0])))
	result, _, errno := unix.Syscall(unix.SYS_IOCTL, uintptr(share), request, uintptr(unsafe.Pointer(arg)))
	runtime.KeepAlive(name)
	if errno != 0 {
		return 0, errno
	}
	return result, nil
}
