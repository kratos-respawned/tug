#!/bin/bash
# Fill 3 GB in a volume, delete it inside the container, and watch the data image's real size on the Mac.
export DOCKER_CONTEXT=tug
image=$HOME/.tug/data.img
real() { echo "$(stat -f %b "$image") * 512 / 1000000000" | bc -l | xargs printf "%.2f GB"; }
echo "start: $(real)"
docker run --rm -v tugtest-fill:/v alpine sh -c 'dd if=/dev/urandom of=/v/f bs=1M count=3000 2>/dev/null; sync'
echo "after fill: $(real)"
docker run --rm -v tugtest-fill:/v alpine sh -c 'rm /v/f; sync'
for t in 0 15 30 45 60 75 90 105 120 135 150; do
  [ $t -gt 0 ] && sleep 15
  echo "deleted +${t}s: $(real)"
done
docker volume rm tugtest-fill >/dev/null
