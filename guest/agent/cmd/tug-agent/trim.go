package main

import (
	"log"
	"os"
	"unsafe"

	"golang.org/x/sys/unix"
)

// _IOWR('X', 121, struct fstrim_range)
const fitrim = 0xc0185879

// The Mac gets disk space back only for blocks the guest trims.
func trim(mount string) {
	folder, err := os.Open(mount)
	if err != nil {
		return
	}
	defer folder.Close()
	whole := struct{ start, length, minimum uint64 }{length: ^uint64(0)}
	_, _, errno := unix.Syscall(unix.SYS_IOCTL, folder.Fd(), fitrim, uintptr(unsafe.Pointer(&whole)))
	if errno != 0 {
		log.Printf("trim %s: %v", mount, errno)
	}
}
