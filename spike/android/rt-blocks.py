# Where the Mac's memory for the guest sits, one 128 KiB block of guest RAM at a time.
#   guest              in the VM as root with the host's /proc: each block's pages by kind, from /proc/kpageflags
#   other              in the VM: the raw flags, users and memory cgroup of the "other" pages in partly free blocks
#   join <guest> <vmmap -v -w of tugd>   on the Mac: what the Mac holds of each block next to what the guest keeps in it
import re, struct, sys

BLOCK_PAGES = 32  # 128 KiB of 4 KiB pages, libkrun's reclaim block (patch 0012)
LRU, SLAB, BUDDY, ANON, NOPAGE, PGTABLE, RESERVED = 5, 7, 10, 12, 20, 26, 32
KINDS = ("free", "anon", "file", "slab", "pagetable", "reserved", "other")


def guest(describe=False):
    first, last = None, None
    for line in open("/proc/iomem"):
        if "System RAM" in line:
            start, end = (int(x, 16) for x in line.split(":")[0].strip().split("-"))
            first = start >> 12 if first is None else min(first, start >> 12)
            last = (end + 1) >> 12 if last is None else max(last, (end + 1) >> 12)
    for name in () if describe else ("meminfo", "buddyinfo", "pagetypeinfo"):
        for line in open(f"/proc/{name}"):
            print(f"# {name} {line.rstrip()}")
    print(f"# base {first << 12:#x}")
    pages = last - first
    with open("/proc/kpageflags", "rb") as f:
        f.seek(first * 8)
        flags = struct.unpack(f"{pages}Q", f.read(pages * 8))
    with open("/proc/kpagecount", "rb") as f:
        f.seek(first * 8)
        counts = struct.unpack(f"{pages}Q", f.read(pages * 8))
    with open("/proc/kpagecgroup", "rb") as f:
        f.seek(first * 8)
        cgroups = struct.unpack(f"{pages}Q", f.read(pages * 8))
    others = {}
    # Only the head page of a free buddy block is flagged; the rest of it reads as flags 0, count 0. A head can
    # cover at most as many pages as its pfn's alignment allows, so the run stops there.
    free_left = 0
    seen = [0] * len(KINDS)
    block_free = []
    for i in range(pages):
        page, count = flags[i], counts[i]
        if page >> NOPAGE & 1 or page >> RESERVED & 1:
            kind, free_left = 5, 0
        elif page >> BUDDY & 1:
            pfn = first + i
            kind, free_left = 0, (1 << min((pfn & -pfn).bit_length() - 1, 10)) - 1
        elif free_left and page == 0 and count == 0:
            kind, free_left = 0, free_left - 1
        else:
            free_left = 0
            kind = 3 if page >> SLAB & 1 else 4 if page >> PGTABLE & 1 else 1 if page >> ANON & 1 else 2 if page >> LRU & 1 else 6
        seen[kind] += 1
        block_free.append(kind == 0)
        if i % BLOCK_PAGES == BLOCK_PAGES - 1 and describe:
            if 0 < seen[0] < BLOCK_PAGES:
                for j in range(i - BLOCK_PAGES + 1, i + 1):
                    if not block_free[j - i + BLOCK_PAGES - 1] and not flags[j] >> SLAB & 1 and not flags[j] >> PGTABLE & 1 \
                            and not flags[j] >> ANON & 1 and not flags[j] >> LRU & 1 and not flags[j] >> RESERVED & 1:
                        key = (hex(flags[j]), counts[j] > 0, cgroups[j] > 1)
                        others[key] = others.get(key, 0) + 1
            seen, block_free = [0] * len(KINDS), []
        elif i % BLOCK_PAGES == BLOCK_PAGES - 1:
            # Free pages a smaller reclaim block would take: those in wholly free aligned 64, 32 and 16 KiB pieces.
            smaller = [sum(n for s in range(0, BLOCK_PAGES, n) if all(block_free[s:s + n])) for n in (16, 8, 4)]
            print(i // BLOCK_PAGES, *seen, *smaller)
            seen, block_free = [0] * len(KINDS), []
    for (page, mapped, charged), count in sorted(others.items(), key=lambda item: -item[1])[:15]:
        print(f"flags {page} mapped {mapped} in a memory cgroup {charged}: {count * 4 / 1024:.1f} MB")


def size(text):
    number, unit = float(text[:-1]) if text[-1] in "KMG" else float(text), text[-1]
    return number * {"K": 1 << 10, "M": 1 << 20, "G": 1 << 30}.get(unit, 1)


def join(guest_file, vmmap_file):
    blocks, notes = {}, []
    for line in open(guest_file):
        if line.startswith("#"):
            notes.append(line)
        elif line.strip():
            idx, *values = map(int, line.split())
            blocks[idx] = values
    footprint, resident = None, {}
    for line in open(vmmap_file):
        if line.startswith("Physical footprint:"):
            footprint = size(line.split()[-1])
        match = re.match(r"Untagged\s+([0-9a-f]+)-([0-9a-f]+)\s+\[\s*(\S+)\s+(\S+)\s+(\S+)\s+(\S+)\]", line)
        if match:
            resident[int(match[1], 16)] = size(match[4])
    base = min(resident)
    mac = {(start - base) >> 17: value for start, value in resident.items()}
    mb = lambda value: value / 1e6
    page = 4096
    in_ram = sum(mac.values())
    print(f"footprint {mb(footprint):.0f} MB; guest RAM blocks held by the Mac {mb(in_ram):.0f} MB ({len(mac)} blocks); "
          f"outside guest RAM {mb(footprint - in_ram):.0f} MB")
    totals = [sum(kinds[k] for kinds in blocks.values()) for k in range(len(KINDS))]
    memfree = next(int(n.split()[3]) for n in notes if n.startswith("# meminfo MemFree:")) * 1024
    print("guest pages by kind, MB: " + ", ".join(f"{name} {mb(count * page):.0f}" for name, count in zip(KINDS, totals))
          + f"; MemFree {mb(memfree):.0f}")
    groups, smaller_free, smaller_back = {}, [0, 0, 0], [0, 0, 0]
    for idx, values in blocks.items():
        kinds, smaller = values[:len(KINDS)], values[len(KINDS):] or [0, 0, 0]
        free, used = kinds[0], BLOCK_PAGES - kinds[0]
        kernel = kinds[3] + kinds[4] + kinds[5] + kinds[6]
        group = ("whole free" if free == BLOCK_PAGES else "no free" if free == 0
                 else "partly free, kernel pages in it" if kernel else "partly free, only anon and file")
        held = mac.get(idx, 0)
        g = groups.setdefault(group, dict(blocks=0, held=0, free=0, used=0, excess=0, kernel=0))
        g["blocks"] += 1
        g["held"] += held
        g["free"] += free * page
        g["used"] += used * page
        g["kernel"] += kernel * page
        # What the Mac holds beyond the pages the guest uses: free guest memory it has not taken back.
        g["excess"] += max(0, held - used * page)
        if 0 < free < BLOCK_PAGES:
            for n in range(3):
                smaller_free[n] += smaller[n] * page
                smaller_back[n] += min(max(0, held - used * page), smaller[n] * page)
    print(f"{'blocks':<34}{'count':>7}{'Mac holds':>11}{'guest used':>12}{'guest free':>12}{'Mac beyond used':>17}{'kernel pages':>14}")
    for name in ("whole free", "partly free, only anon and file", "partly free, kernel pages in it", "no free"):
        g = groups.get(name, dict(blocks=0, held=0, free=0, used=0, excess=0, kernel=0))
        print(f"{name:<34}{g['blocks']:>7}{mb(g['held']):>9.0f}MB{mb(g['used']):>10.0f}MB{mb(g['free']):>10.0f}MB"
              f"{mb(g['excess']):>15.0f}MB{mb(g['kernel']):>12.0f}MB")
    print("in partly free blocks, free in wholly free 64/32/16 KiB pieces: " + "/".join(f"{mb(v):.0f}" for v in smaller_free)
          + " MB; of what the Mac holds there beyond used, at most " + "/".join(f"{mb(v):.0f}" for v in smaller_back) + " MB")
    for line in notes:
        if line.startswith(("# buddyinfo", "# meminfo MemFree", "# meminfo Slab", "# meminfo PageTables", "# meminfo KernelStack", "# meminfo VmallocUsed")):
            print(line.rstrip()[2:])


if __name__ == "__main__":
    if sys.argv[1] == "join":
        join(sys.argv[2], sys.argv[3])
    else:
        guest(describe=sys.argv[1] == "other")
