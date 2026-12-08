#!/bin/bash
# What the Mac really gets back when the VM stops, next to the footprint it showed: vm_stat before and after tug stop.
# usage: stop_cost.sh
source "$(dirname "$0")/env.sh"
counts() {
  vm_stat | awk '
    /Pages free/{free=$3} /Pages speculative/{free+=$3} /Anonymous pages/{anon=$3} /Pages wired down/{wired=$4}
    /occupied by compressor/{compressor=$5} /stored in compressor/{stored=$5}
    END{printf "%.0f %.0f %.0f %.0f %.0f", free*16384/1048576, anon*16384/1048576, wired*16384/1048576, compressor*16384/1048576, stored*16384/1048576}'
}
pid=$(tugd_pid)
shown=$("$procmem" "$pid" | awk '{print $1}')
compressed=$(top -l 1 -pid "$pid" -stats cmprs | tail -1)
before=($(counts))
stop_vm
sleep 2
after=($(counts))
echo "footprint before stop ${shown} MB (top says ${compressed} of it compressed)"
echo "free pages ${before[0]} -> ${after[0]} MB ($((after[0] - before[0])))"
echo "anonymous pages in memory ${before[1]} -> ${after[1]} MB ($((after[1] - before[1])))"
echo "wired ${before[2]} -> ${after[2]} MB ($((after[2] - before[2])))"
echo "compressor holds ${before[3]} -> ${after[3]} MB ($((after[3] - before[3]))), for ${before[4]} -> ${after[4]} MB of pages ($((after[4] - before[4])))"
