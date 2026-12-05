#!/bin/zsh
# Usage: DOCKER_CONTEXT=orbstack ./06_disk.sh [runs]
# Sequential write/read of 1 GiB on a named volume with dd, then fio 4k random read/write.
runs=${1:-3}
docker volume create tugbench-disk >/dev/null
d() { docker run --rm --name tugbench-disk -v tugbench-disk:/data "$@"; }
echo "== dd (debian coreutils dd, 1 GiB, bs=1M)"
for i in $(seq 1 $runs); do
  echo "write_fsync $(d debian:stable-slim sh -c 'dd if=/dev/zero of=/data/f bs=1M count=1024 conv=fsync 2>&1 | tail -1')"
  echo "write_direct $(d debian:stable-slim sh -c 'dd if=/dev/zero of=/data/f bs=1M count=1024 oflag=direct 2>&1 | tail -1')"
  echo "read_direct $(d debian:stable-slim sh -c 'dd if=/data/f of=/dev/null bs=1M iflag=direct 2>&1 | tail -1')"
  echo "read_cold $(d --privileged debian:stable-slim sh -c 'sync; echo 3 > /proc/sys/vm/drop_caches 2>/dev/null; dd if=/data/f of=/dev/null bs=1M 2>&1 | tail -1')"
done
echo "== fio 4k random, 30s each, 512 MiB file, iodepth 32, direct"
for i in $(seq 1 $runs); do
  d alpine sh -c 'apk add -q fio >/dev/null 2>&1; cd /data;
    for rw in randread randwrite; do
      fio --name=$rw --rw=$rw --bs=4k --size=512m --iodepth=32 --ioengine=libaio --direct=1 \
          --runtime=30 --time_based --group_reporting --output-format=terse --terse-version=3 \
        | awk -F";" -v rw=$rw "{ if (rw==\"randread\") print rw, \"iops=\" \$8, \"bw_kib=\" \$7; else print rw, \"iops=\" \$49, \"bw_kib=\" \$48 }";
    done; rm -f /data/randread* /data/randwrite*'
done
docker volume rm tugbench-disk >/dev/null
