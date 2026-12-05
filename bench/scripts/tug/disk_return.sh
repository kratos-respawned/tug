#!/bin/zsh
# Usage: ./disk_return.sh [data image]   Does deleting images inside the guest shrink the data
# image on APFS? Pulls about 2 GB of images, deletes them, runs fstrim, and records the
# allocated size (stat -f %b, 512-byte blocks) after each step.
export DOCKER_CONTEXT=${DOCKER_CONTEXT:-tug}
image=${1:-$HOME/.tug/data.img}
images=(python:3.12 golang:1.23)

allocated() { printf "%.2f GB" $(( $(stat -f %b $image) * 512 / 1e9 )) }
guest() { docker run --rm --privileged --pid=host alpine nsenter -t 1 -m sh -c "$1" }

echo "start: $(allocated)"
for name in $images; do docker pull -q $name; done
docker system df | sed -n '1,2p'
echo "after pull: $(allocated)"
docker rmi $images >/dev/null
docker builder prune -af >/dev/null 2>&1
sync
echo "after rmi: $(allocated)"
guest 'sync; fstrim -v /data'
sleep 5
echo "after fstrim: $(allocated)"
