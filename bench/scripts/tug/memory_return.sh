#!/bin/zsh
# Usage: ./memory_return.sh   Does guest memory come back to macOS? With the VM running.
# Fills about 4 GiB of guest RAM and 2 GiB of page cache, frees it, then records the footprint of
# tugd (which holds the VM) after each step. libkrun's free page reporting gives memory back on
# its own; drop caches and compaction are tried too. A sampler logs the footprint every 2 s to $SAMPLES.
source ${0:A:h}/tug.sh
samples=${SAMPLES:-$tug_root/bench/results/phase3/memory_samples.txt}
vm_pid=$(pgrep -f $PROC_PATTERN)

footprint() { vmmap --summary $1 2>/dev/null | sed -n 's/^Physical footprint: *//p' }
guest() { docker run --rm --privileged --pid=host alpine nsenter -t 1 -m sh -c "$1" }
record() {
  local used=$(guest "free -m | awk '/Mem:/{print \"used=\"\$3\" free=\"\$4\" buff_cache=\"\$6}'")
  printf "%s %-34s tugd=%s guest: %s\n" $(date +%T) "$1" "$(footprint $vm_pid)" "$used"
}

(while kill -0 $vm_pid 2>/dev/null; do echo "$(date +%T) $(footprint $vm_pid)"; sleep 2; done) > $samples &
sampler=$!

record "start"
docker run --rm --tmpfs /fill:size=5g alpine dd if=/dev/zero of=/fill/f bs=1M count=4096 2>&1 | tail -1
record "after 4 GiB touched and freed"
docker run --rm alpine sh -c 'dd if=/dev/zero of=/f bs=1M count=2048 2>/dev/null; cat /f >/dev/null; rm /f'
record "after 2 GiB page cache file"
sleep 60
record "60 s later, no action"
guest 'sync; echo 3 > /proc/sys/vm/drop_caches'
sleep 10
record "drop_caches + 10 s"
guest 'echo 1 > /proc/sys/vm/compact_memory'
sleep 10
record "compact_memory + 10 s"
for minutes in 1 3 5; do
  sleep $(( minutes == 1 ? 50 : 120 ))
  record "$minutes min after the last step"
done
echo "== reuse: touch 4 GiB again"
docker run --rm --tmpfs /fill:size=5g alpine dd if=/dev/zero of=/fill/f bs=1M count=4096 2>&1 | tail -1
record "after second 4 GiB fill"
guest 'grep -E "MemTotal|MemFree" /proc/meminfo'
kill $sampler
echo "peak: $(awk '{print $2}' $samples | sort -h | tail -1)"
