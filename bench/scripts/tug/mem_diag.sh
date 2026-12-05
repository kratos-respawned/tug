#!/bin/zsh
# Usage: ./mem_diag.sh   Where the guest's memory is, next to the Mac footprint of tugd: free memory by
# buddy order, pages held in per-CPU lists, the free page reporting order, and meminfo.
source ${0:A:h}/tug.sh
pid=$(pgrep -f $PROC_PATTERN)
echo "tugd physical footprint: $(vmmap --summary $pid 2>/dev/null | sed -n 's/^Physical footprint: *//p')"
docker run --rm --privileged --pid=host alpine nsenter -t 1 -m sh -c '
  echo "cpus $(nproc), page size $(getconf PAGESIZE), reporting order $(cat /sys/module/page_reporting/parameters/page_reporting_order)"
  grep -E "^(MemTotal|MemFree|Cached|Buffers|AnonPages|Slab|SReclaimable|SUnreclaim|KernelStack|PageTables|Percpu|Shmem):" /proc/meminfo | tr -s " " | tr "\n" ";"; echo
  awk "\$1==\"Node\" { printf \"free %s:\", \$4; t=0; for (i=5;i<=NF;i++) { mb=\$i*4*2^(i-5)/1024; t+=mb; printf \" o%d=%.0fM\", i-5, mb }; printf \" total %.0fM\n\", t }" /proc/buddyinfo
  awk "/pagesets/ {p=1} p && /count:/ {c+=\$2} END {printf \"pages in per-CPU lists: %.0f MiB\n\", c*4/1024}" /proc/zoneinfo
  echo "percpu_pagelist_high_fraction $(cat /proc/sys/vm/percpu_pagelist_high_fraction)"'
