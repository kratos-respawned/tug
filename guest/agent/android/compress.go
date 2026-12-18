package android

import (
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"unsafe"

	"golang.org/x/sys/unix"
)

// compressFrozen moves a frozen instance's memory into swap compressed in the VM's own RAM (zram), then compacts,
// so the Mac takes back everything but the compressed copy. A frozen process touches none of it until it thaws,
// and then only one page fault at a time.
func compressFrozen(i Instance) error {
	if err := ensureCompressedSwap(); err != nil {
		return err
	}
	pageOut(i)
	// Asked for all of memory.current, most of it file pages it may not take, reclaim left about 20 MB of a new
	// spare's anonymous memory and shmem; asked for what can go to swap, it takes them.
	for pass := 0; pass < 5 && swappable(i) > 2<<20; pass++ {
		writeControl(filepath.Join(i.cgroupFiles(), "memory.reclaim"), strconv.FormatInt(swappable(i), 10)+" swappiness=max")
	}
	writeControl("/proc/sys/vm/compact_memory", "1")
	return nil
}

// swappable is the cgroup's anonymous memory and shmem, which swap can take.
func swappable(i Instance) int64 {
	text, _ := os.ReadFile(filepath.Join(i.cgroupFiles(), "memory.stat"))
	var total int64
	for _, line := range strings.Split(string(text), "\n") {
		if name, amount, _ := strings.Cut(line, " "); name == "anon" || name == "shmem" {
			value, _ := strconv.ParseInt(amount, 10, 64)
			total += value
		}
	}
	return total
}

func memoryUse(i Instance) int64 {
	text, _ := os.ReadFile(filepath.Join(i.cgroupFiles(), "memory.current"))
	value, _ := strconv.ParseInt(strings.TrimSpace(string(text)), 10, 64)
	return value
}

// pageOut asks the kernel to page out every mapping of the frozen processes. Unlike memory.reclaim it also
// reaches file pages another instance was charged for, and drops those only this instance maps.
func pageOut(i Instance) {
	filepath.WalkDir(i.cgroupFiles(), func(path string, entry fs.DirEntry, err error) error {
		if err != nil || !entry.IsDir() {
			return nil
		}
		processes, _ := os.ReadFile(filepath.Join(path, "cgroup.procs"))
		for _, field := range strings.Fields(string(processes)) {
			if pid, err := strconv.Atoi(field); err == nil {
				pageOutProcess(pid)
			}
		}
		return nil
	})
}

func pageOutProcess(pid int) {
	maps, err := os.ReadFile(fmt.Sprintf("/proc/%d/maps", pid))
	if err != nil {
		return
	}
	pidfd, err := unix.PidfdOpen(pid, 0)
	if err != nil {
		return
	}
	defer unix.Close(pidfd)
	// struct iovec pairs: where each mapping starts and its length.
	var ranges []uint64
	for _, line := range strings.Split(string(maps), "\n") {
		var start, end uint64
		if _, err := fmt.Sscanf(line, "%x-%x", &start, &end); err == nil {
			ranges = append(ranges, start, end-start)
		}
	}
	for len(ranges) > 0 {
		batch := ranges[:min(len(ranges), 2*1024)]
		advised, _, errno := unix.Syscall6(unix.SYS_PROCESS_MADVISE, uintptr(pidfd), uintptr(unsafe.Pointer(&batch[0])),
			uintptr(len(batch)/2), unix.MADV_PAGEOUT, 0, 0)
		if errno != 0 {
			advised = 0
		}
		// The kernel stops at the first mapping it cannot page out, such as the vDSO; the next call starts after it.
		done := 0
		for left := uint64(advised); done < len(batch) && left >= batch[done+1]; done += 2 {
			left -= batch[done+1]
		}
		if done < len(batch) {
			done += 2
		}
		ranges = ranges[done:]
	}
}

func ensureCompressedSwap() error {
	swaps, err := os.ReadFile("/proc/swaps")
	if err != nil || strings.Contains(string(swaps), "/dev/zram") {
		return err
	}
	added, err := os.ReadFile("/sys/class/zram-control/hot_add")
	if err != nil {
		return err
	}
	device := "zram" + strings.TrimSpace(string(added))
	// zram allocates only what it stores, so its size is a ceiling, not a reservation.
	if err := os.WriteFile("/sys/block/"+device+"/disksize", []byte(strconv.FormatInt(memoryTotal(), 10)), 0); err != nil {
		return err
	}
	// Only reclaim that asks for swap, as compressFrozen does, may use it: Docker's containers keep their memory as
	// before, and tug-agent's own page cache reclaim stays on file pages.
	if err := os.WriteFile("/proc/sys/vm/swappiness", []byte("0"), 0); err != nil {
		return err
	}
	return run([][]string{{"mkswap", "/dev/" + device}, {"swapon", "/dev/" + device}})
}

func memoryTotal() int64 {
	var info unix.Sysinfo_t
	unix.Sysinfo(&info)
	return int64(info.Totalram) * int64(info.Unit)
}

// memory.reclaim answers EAGAIN when it freed less than asked, and os.WriteFile would then wait for good.
func writeControl(path, value string) {
	file, err := unix.Open(path, unix.O_WRONLY|unix.O_CLOEXEC, 0)
	if err != nil {
		return
	}
	unix.Write(file, []byte(value))
	unix.Close(file)
}
