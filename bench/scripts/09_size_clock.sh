#!/bin/zsh
# Usage: DOCKER_CONTEXT=orbstack DATA_IMG=<path> APP=<path> ./09_size_clock.sh [runs]
# Disk use of the runtime (app bundle, data image allocated vs logical) and docker system df.
# Clock skew between the Mac and a container, read only.
source ${0:A:h}/lib.sh
runs=${1:-5}
app=${APP:-/Applications/OrbStack.app}
img=${DATA_IMG:-"$HOME/Library/Group Containers/HUAQ24HBR6.dev.orbstack/data/data.img.raw"}
echo "== size"
echo "app $(du -sh $app | cut -f1)"
# du is blocked by TCC for the group container, stat still works on the file itself.
stat -f '%b %z' "$img" | awk '{printf "data_img allocated=%.2f GB logical=%.1f GB\n", $1*512/1e9, $2/1e9}'
docker system df
echo "== clock skew (container date minus mac date, ms; includes half the docker exec round trip)"
docker rm -f tugbench-clock >/dev/null 2>&1
docker run -d --name tugbench-clock alpine sleep 600 >/dev/null
docker exec tugbench-clock apk add -q coreutils >/dev/null 2>&1
skews=()
for i in $(seq 1 $runs); do
  t0=$EPOCHREALTIME
  c=$(docker exec tugbench-clock date -u +%s.%N)
  t1=$EPOCHREALTIME
  s=$(( (c - (t0 + t1) / 2) * 1000 ))
  rt=$(( (t1 - t0) * 1000 ))
  printf "skew_ms=%.2f roundtrip_ms=%.1f\n" $s $rt
  skews+=($s)
done
echo "skew: $(printf '%s\n' $skews | stats)"
echo "mac  $(date -u)"
echo "ctr  $(docker run --rm --name tugbench-date alpine date -u)"
docker rm -f tugbench-clock >/dev/null
echo "== versions"
orb version 2>/dev/null | head -1
docker version --format 'docker server {{.Server.Version}}'
docker info --format 'kernel {{.KernelVersion}} ncpu={{.NCPU}} mem={{.MemTotal}}'
