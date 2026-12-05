#!/bin/zsh
# Usage: ./threads.sh [seconds]   Multithreaded correctness of amd64 programs on Tug: mt.go for the given
# time (300 by default), parallel sha256sum against the Mac's sum, and mt.go with FEX's x86 memory order
# turned off, which must fail to show the check can see the fault.
export DOCKER_CONTEXT=${DOCKER_CONTEXT:-tug}
seconds=${1:-300}
bin=${0:A:h:h:h:h}/tmp/x86
amd64=(docker run --rm --platform linux/amd64 -v $bin:/x:ro)
if [[ ! -x $bin/mt-amd64 ]]; then
  mkdir -p $bin
  docker --context ${BUILD_CONTEXT:-orbstack} run --rm --name tugbuild-mt -v ${0:A:h}:/src:ro -v $bin:/out -v tugbuild-cache:/cache \
    alpine:latest sh -euc 'apk add -q go; export GOCACHE=/cache/go-build GOPATH=/cache/go CGO_ENABLED=0
      mkdir /w && cp /src/mt.go /w && cd /w && go mod init mt 2>/dev/null
      GOARCH=amd64 go build -o /out/mt-amd64 . && GOARCH=arm64 go build -o /out/mt-arm64 .'
fi

echo "== mt.go, arm64, one round"
docker run --rm --platform linux/arm64 -v $bin:/x:ro alpine /x/mt-arm64
echo "== mt.go, amd64, $seconds s"
$amd64 alpine /x/mt-amd64 $seconds | awk '/FAIL/ || NR <= 2 { print } { last = $0 } END { print last }'
echo "== 8 sha256sum at once, 5 rounds, against the Mac"
[[ -f $bin/random ]] || head -c 268435456 /dev/urandom > $bin/random
want=$(shasum -a 256 $bin/random | cut -d' ' -f1)
$amd64 alpine sh -c "for round in 1 2 3 4 5; do
  for i in 1 2 3 4 5 6 7 8; do sha256sum /x/random & done | cut -d' ' -f1 | sort | uniq -c | tr -s ' '
done" | awk -v want=$want '{ ok = ($1 == 8 && $2 == want); print "round " NR ": " $1 " of 8 sums equal the Mac sum: " (ok ? "yes" : "NO") }'
echo "== mt.go, amd64, FEX told not to keep x86 memory order (FEX_TSOENABLED=0), 20 s"
$amd64 -e FEX_TSOENABLED=0 alpine /x/mt-amd64 20 | awk '/FAIL/ { print; found = 1; exit } { last = $0 } END { if (!found) print "no fault seen: " last }'
