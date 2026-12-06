# One line of what the Mac and the guest say about memory right now.
sample() {
  local pid; pid=$(tugd_pid)
  set -- $("$procmem" "$pid")
  local guest_line
  guest_line=$(guest sh -c 'cat /proc/meminfo; echo BUDDY; cat /proc/buddyinfo' 2>/dev/null | awk '
    /^BUDDY/{m=1; next}
    m==0 {v[$1]=$2}
    m==1 {for (i=5; i<=NF; i++) { b=$i*4*2^(i-5); o[i-5]+=b; if (i-5 < 7) small+=b; else big+=b }}
    END {printf "used=%.0f free=%.0f cache=%.0f active_file=%.0f inactive_file=%.0f mapped=%.0f anon=%.0f shmem=%.0f slab=%.0f sreclaimable=%.0f pagetables=%.0f kernelstack=%.0f free_under_512k=%.0f free_512k_up=%.0f free_by_order=", 
      (v["MemTotal:"]-v["MemAvailable:"])/1024, v["MemFree:"]/1024, (v["Cached:"]+v["Buffers:"])/1024, v["Active(file):"]/1024, v["Inactive(file):"]/1024, v["Mapped:"]/1024, v["AnonPages:"]/1024, v["Shmem:"]/1024,
      v["Slab:"]/1024, v["SReclaimable:"]/1024, v["PageTables:"]/1024, v["KernelStack:"]/1024, small/1024, big/1024;
      for (i=0;i<=10;i++) printf "%.0f%s", o[i]/1024, (i<10 ? "," : "")}')
  echo "footprint=$1 rss=$2 cpu_s=$3 $guest_line"
}
