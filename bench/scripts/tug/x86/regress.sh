#!/bin/zsh
# Usage: ./regress.sh [seconds] [docker run args...]   Builds sigctx.c and smc.c for x86-64 and runs every mode
# on Tug, 3 s each by default: signal contexts as Go, .NET and HotSpot use them, and code written at run time.
# All must pass under FEX. With --label tug.x86=qemu, smc mirror and remap fail: QEMU does not see such writes.
export DOCKER_CONTEXT=${DOCKER_CONTEXT:-tug}
seconds=${1:-3}; shift
bin=${0:A:h:h:h:h}/tmp/x86
mkdir -p $bin
docker --context ${BUILD_CONTEXT:-orbstack} run --rm --name ${BUILD_NAME:-tugbuild}-x86cc -v ${0:A:h}:/src:ro -v $bin:/out ubuntu:24.04 sh -euc '
  apt-get -qq update >/dev/null
  DEBIAN_FRONTEND=noninteractive apt-get -qq install -y --no-install-recommends gcc-x86-64-linux-gnu libc6-dev-amd64-cross >/dev/null 2>&1
  for program in sigctx smc; do x86_64-linux-gnu-gcc -O1 -static -pthread -o /out/$program /src/$program.c; done'
failed=0
for test in "sigctx redirect" "sigctx inject" "sigctx edit" "sigctx frame" "sigctx prompt" "sigctx poll" "sigctx null" \
            "smc patch" "smc fresh" "smc flip" "smc mirror" "smc remap"; do
  result=$(docker run --rm --name x86fix-regress -v $bin:/x:ro "$@" alpine /x/${=test} $seconds 2>&1 | tail -1)
  [[ $result == PASS* ]] || { failed=$((failed + 1)); result="FAIL $test: $result" }
  echo $result
done
echo "failed=$failed"
exit $(( failed > 0 ))
