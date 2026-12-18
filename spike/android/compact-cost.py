# Times one compaction of the guest's memory as tug-agent runs it: wall time and the CPU the writing thread spent,
# with the free memory in blocks under 128 KiB before and after. Usage, as root in the VM: python3 compact-cost.py
import resource
import time


def scattered_mib():
    total = 0
    for line in open("/proc/buddyinfo"):
        counts = line.split()[4:9]
        total += sum(int(count) << order for order, count in enumerate(counts))
    return total * 4 // 1024


def isolated():
    for line in open("/proc/vmstat"):
        if line.startswith("compact_isolated "):
            return int(line.split()[1])


before, pages = scattered_mib(), isolated()
cpu, wall = resource.getrusage(resource.RUSAGE_SELF), time.perf_counter()
with open("/proc/sys/vm/compact_memory", "w") as control:
    control.write("1")
wall, after_cpu = time.perf_counter() - wall, resource.getrusage(resource.RUSAGE_SELF)
spent = after_cpu.ru_stime - cpu.ru_stime + after_cpu.ru_utime - cpu.ru_utime
print(f"wall_ms={wall * 1000:.1f} cpu_ms={spent * 1000:.1f} scattered_mib={before}->{scattered_mib()} "
      f"isolated_pages={isolated() - pages}")
