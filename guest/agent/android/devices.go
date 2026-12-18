package android

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"unsafe"

	"golang.org/x/sys/unix"
)

// BINDER_CTL_ADD from linux/android/binderfs.h: _IOWR('b', 1, struct binderfs_device).
const binderAdd = 0xC1086201

type binderfsDevice struct {
	name  [256]byte
	major uint32
	minor uint32
}

// Android's /dev as Waydroid binds it, the nodes the VM has of these; binder comes from the instance's binderfs.
var devices = map[string]string{"null": "/dev/null", "zero": "/dev/zero", "full": "/dev/full", "tty": "/dev/tty",
	"fuse": "/dev/fuse", "uhid": "/dev/uhid", "tun": "/dev/net/tun", "dma_heap/system": "/dev/dma_heap/system",
	"dri/renderD128": renderNode}

func makeDevices(i Instance) error {
	folder := filepath.Join(i.runtimeDir(), "dev")
	os.RemoveAll(folder)
	if err := os.MkdirAll(filepath.Join(folder, "input"), 0o755); err != nil {
		return err
	}
	if err := os.Chown(filepath.Join(folder, "input"), 1000, 1000); err != nil {
		return err
	}
	for name, source := range devices {
		var stat unix.Stat_t
		if unix.Stat(source, &stat) != nil || (source == renderNode && !hasGPU()) {
			continue
		}
		if err := os.MkdirAll(filepath.Dir(filepath.Join(folder, name)), 0o755); err != nil {
			return err
		}
		if err := unix.Mknod(filepath.Join(folder, name), unix.S_IFCHR|0o666, int(stat.Rdev)); err != nil {
			return err
		}
		os.Chmod(filepath.Join(folder, name), 0o666)
	}
	return nil
}

// The composer hands the Mac's pointer and keys to InputFlinger through these pipes.
var inputPipes = []string{"wl_pointer_events", "wl_keyboard_events", "wl_touch_events", "wl_tablet_events"}

// holdInputPipes makes the composer's input pipes and holds each open, read and write, until the instance ends:
// Android's init opens every node in /dev/input once while it boots, read-only, and a pipe with no writer would
// keep it waiting for good. The agent never reads, so every event still goes to InputFlinger.
func holdInputPipes(i Instance) ([]*os.File, error) {
	var held []*os.File
	for _, name := range inputPipes {
		path := filepath.Join(i.runtimeDir(), "dev", "input", name)
		if err := unix.Mkfifo(path, 0o660); err != nil {
			return held, err
		}
		os.Chown(path, 1000, 1000)
		pipe, err := os.OpenFile(path, os.O_RDWR, 0)
		if err != nil {
			return held, err
		}
		held = append(held, pipe)
	}
	return held, nil
}

// mountBinder gives the instance a binderfs of its own, so its service managers see only its own processes.
// The kernel makes no devices in a new binderfs (CONFIG_ANDROID_BINDER_DEVICES is empty), so they are added here.
func mountBinder(i Instance) error {
	folder := filepath.Join(i.runtimeDir(), "binderfs")
	exec.Command("umount", folder).Run()
	if err := os.MkdirAll(folder, 0o755); err != nil {
		return err
	}
	if err := unix.Mount("binder", folder, "binder", 0, ""); err != nil {
		return fmt.Errorf("binderfs: %w", err)
	}
	control, err := os.Open(filepath.Join(folder, "binder-control"))
	if err != nil {
		return err
	}
	defer control.Close()
	for _, name := range []string{"binder", "hwbinder", "vndbinder"} {
		var device binderfsDevice
		copy(device.name[:], name)
		if _, _, errno := unix.Syscall(unix.SYS_IOCTL, control.Fd(), binderAdd, uintptr(unsafe.Pointer(&device))); errno != 0 {
			return fmt.Errorf("binder device %s: %w", name, errno)
		}
		os.Chmod(filepath.Join(folder, name), 0o666)
	}
	return nil
}
