# Maps a file read-only and touches every 4 KiB page, as a process mapping a .so or .dex does, then holds the
# mapping until stdin closes. Usage: python3 dax-probe.py <file>
import mmap
import sys

with open(sys.argv[1], "rb") as file:
    pages = mmap.mmap(file.fileno(), 0, prot=mmap.PROT_READ)
    total = sum(pages[offset] for offset in range(0, len(pages), 4096))
    print(f"mapped and read {len(pages) >> 20} MiB ({total})", flush=True)
    sys.stdin.read()
