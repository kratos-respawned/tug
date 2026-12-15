# Copies each dma-buf the compositor holds (pidfd_getfd), maps it and counts non-zero bytes, to see whether
# GPU-drawn pixels reach a CPU mapping.
import ctypes, mmap, os, sys
libc = ctypes.CDLL(None, use_errno=True)
pid = int(sys.argv[1])
pidfd = os.pidfd_open(pid)
for fd in sorted(os.listdir(f"/proc/{pid}/fd"), key=int):
    if not os.readlink(f"/proc/{pid}/fd/{fd}").startswith("/dmabuf"):
        continue
    f = libc.syscall(438, pidfd, int(fd), 0)
    if f < 0:
        print(fd, "pidfd_getfd errno", ctypes.get_errno()); continue
    size = 1080 * 2400 * 4
    m = mmap.mmap(f, size, mmap.MAP_SHARED, mmap.PROT_READ)
    data = m[:size]
    print(fd, size, "nonzero bytes", size - data.count(0), "first", data[:8].hex(), "middle", data[size // 2:size // 2 + 8].hex())
