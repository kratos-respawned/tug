# What keeps the guest's free memory from being handed back, by block of the given order (default 7, 512 KiB).
# Run in the guest as root with the host's /proc: docker run --rm --privileged --pid=host -v <this folder>:/s python:3.12-slim python3 /s/blocks.py [order]
import struct, sys

order = int(sys.argv[1]) if len(sys.argv) > 1 else 7
block = 1 << order
BUDDY, SLAB, PGTABLE, ANON, LRU, RESERVED, NOPAGE, HUGE, TAIL, HEAD = 10, 7, 26, 12, 5, 32, 20, 17, 16, 15

ram = []
for line in open("/proc/iomem"):
    if "System RAM" in line:
        start, end = (int(x, 16) for x in line.split(":")[0].strip().split("-"))
        ram.append((start >> 12, (end + 1) >> 12))

kinds = ("free", "anon", "file", "slab", "pagetable", "reserved", "other")
totals = dict.fromkeys(kinds, 0)
full_free = partly = 0
scattered = dict(movable=0, pinned=0)
pinned_by = dict.fromkeys(kinds, 0)
partly_blocks = dict(movable=0, pinned=0)

def kind(flags):
    if flags >> NOPAGE & 1 or flags >> RESERVED & 1: return "reserved"
    if flags >> BUDDY & 1: return "free"
    if flags >> SLAB & 1: return "slab"
    if flags >> PGTABLE & 1: return "pagetable"
    if flags >> ANON & 1: return "anon"
    if flags >> LRU & 1: return "file"
    return "other"

with open("/proc/kpageflags", "rb") as flags_file, open("/proc/kpagecount", "rb") as count_file:
    for first, last in ram:
        first = (first + block - 1) // block * block
        flags_file.seek(first * 8)
        count_file.seek(first * 8)
        for start in range(first, last - block + 1, block):
            flags = struct.unpack(f"{block}Q", flags_file.read(block * 8))
            counts = struct.unpack(f"{block}Q", count_file.read(block * 8))
            seen = dict.fromkeys(kinds, 0)
            free_run = 0
            for page_flags, count in zip(flags, counts):
                page_kind = kind(page_flags)
                # Only the first page of a free buddy block carries the flag; the pages after it have no flags and no users.
                if page_kind == "free":
                    free_run = 1
                elif page_kind == "other" and free_run and page_flags == 0 and count == 0:
                    page_kind = "free"
                else:
                    free_run = 0
                seen[page_kind] += 1
            for name in kinds:
                totals[name] += seen[name]
            if seen["free"] == block:
                full_free += 1
            elif seen["free"]:
                partly += 1
                unmovable = seen["slab"] + seen["pagetable"] + seen["reserved"] + seen["other"]
                group = "pinned" if unmovable else "movable"
                scattered[group] += seen["free"]
                partly_blocks[group] += 1
                if unmovable:
                    for name in ("slab", "pagetable", "reserved", "other"):
                        pinned_by[name] += seen[name]

mb = lambda pages: pages * 4 // 1024
print(f"block order {order} ({block * 4} KiB)")
print("pages by kind, MB:", {name: mb(count) for name, count in totals.items()})
print(f"whole free blocks: {full_free} ({mb(full_free * block)} MB)")
print(f"partly free blocks holding only anonymous and file pages: {partly_blocks['movable']}, free in them {mb(scattered['movable'])} MB")
print(f"partly free blocks holding kernel pages: {partly_blocks['pinned']}, free in them {mb(scattered['pinned'])} MB; kernel pages there, MB:",
      {name: round(count * 4 / 1024, 1) for name, count in pinned_by.items() if count})
