#!/bin/sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
mkdir -p "$root/build/guest"
docker --context "${BUILD_CONTEXT:-orbstack}" run --rm --name "${BUILD_NAME:-tugbuild-agent}" --sysctl net.ipv6.conf.all.disable_ipv6=1 \
  -v tugbuild-cache:/cache -v "$here":/src -v "$root/build/guest":/out \
  alpine:latest sh -euc '
    apk add -q go
    export GOCACHE=/cache/go-build GOPATH=/cache/go CGO_ENABLED=0 GOOS=linux GOARCH=arm64 GOFLAGS=-mod=mod
    cd /src
    go mod tidy
    go vet ./...
    go test ./...
    for name in tug-agent tug-runc tug-proxy; do
      go build -trimpath -ldflags "-s -w" -o /out/$name ./cmd/$name
    done
  '
echo "tug-agent, tug-runc, tug-proxy -> build/guest/"
