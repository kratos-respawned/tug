#!/bin/zsh
# Three rounds of 180 s: the writer on the DAX frames share (A), then on guest memory, /dev/shm (B's memory, no file).
for round in 1 2 3; do
  for route in A B; do
    if [[ $route == A ]]; then file=/run/tug/frames/video; else file=/dev/shm/video; fi
    docker --context tug-frames exec probe nsenter -t 1 -m /run/writer $file 185 60 > writer_$route$round.out 2>&1 &
    sleep 3
    if [[ $route == A ]]; then ./reader ~/.tug-frames/run/frames/video 175 60 > reader_$route$round.out 2>&1 & fi
    ./disk_watch.sh 180 $route$round > disk_$route$round.out 2>&1
    wait
    sleep 5
  done
done
echo finished > rounds.done
