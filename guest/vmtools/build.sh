#!/bin/sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
mkdir -p "$root/build/guest"
steps='
  export CGO_ENABLED=0 GOOS=linux GOARCH=arm64
  go vet ./...
  GOOS= GOARCH= go test ./message
  go build -trimpath -ldflags "-s -w" -o "$out/tug-guest" .
'
if command -v go >/dev/null; then
  cd "$here"
  out="$root/build/guest" sh -euc "$steps"
else
  docker --context "${BUILD_CONTEXT:-orbstack}" run --rm --name "${BUILD_NAME:-tugbuild-vmtools}" --sysctl net.ipv6.conf.all.disable_ipv6=1 \
    -v tugbuild-cache:/cache -v "$here":/src -v "$root/build/guest":/out \
    alpine:latest sh -euc "
      apk add -q go
      export GOCACHE=/cache/go-build GOPATH=/cache/go out=/out
      cd /src
      $steps"
fi
echo "tug-guest -> build/guest/"
