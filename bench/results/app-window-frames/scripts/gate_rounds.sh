#!/bin/zsh
# Three rounds of the frame-rate cases over shared frames.
cd ${0:A:h}
for round in 1 2 3; do
  for case in "--noise" "--noise --size 1440x900" "--square" ""; do
    echo "round $round [$case] $(python3 gate.py bench 20 ${=case} 2>&1 | tail -1)"
  done
done
echo finished
