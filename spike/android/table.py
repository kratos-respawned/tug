# One row per mem.sh snapshot: the Mac's cost of the VM, Android's Used RAM, and the guest's page cache and
# mapped files, in MB. Usage: python3 table.py <results folder> <label>...
import os
import re
import sys

folder = sys.argv[1]
for label in sys.argv[2:]:
    path = os.path.join(folder, f"mem-{label}")
    mac = re.search(r"hostMemoryBytes (\d+)", open(os.path.join(path, "mac.txt")).read())
    meminfo = dict(re.findall(r"^(\S+):\s+(\d+)", open(os.path.join(path, "vm-meminfo.txt")).read(), re.M))
    cache = (int(meminfo["Cached"]) + int(meminfo["Buffers"])) // 1024
    used = (int(meminfo["MemTotal"]) - int(meminfo["MemAvailable"])) // 1024
    dumpsys = os.path.join(path, "dumpsys-meminfo.txt")
    android = re.search(r"Used RAM:\s+([\d,]+)K", open(dumpsys).read()) if os.path.exists(dumpsys) else None
    android_mb = int(android.group(1).replace(",", "")) // 1024 if android else "-"
    print(f"{label}: mac_MB={int(mac.group(1)) // 1000000} used_ram={android_mb} guest_used={used} cache={cache} "
          f"mapped={int(meminfo['Mapped']) // 1024} anon={int(meminfo['AnonPages']) // 1024}")
