#!/bin/sh
# Builds the static clock test binaries into bench/tmp/clock/ inside a throwaway container.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
out=$(cd "$here/../../.." && pwd)/tmp/clock
mkdir -p "$out"
docker --context "${BUILD_CONTEXT:-orbstack}" run --rm --name "${BUILD_NAME:-tugbuild}-clocktest" \
  -v tugbuild-cache:/cache -v "$here":/src:ro -v "$out":/out alpine:latest sh -euc '
    apk add -q gcc musl-dev go
    gcc -O2 -static -Wall -o /out/clocktest /src/clocktest.c
    cd /tmp && cp /src/now.go . && GOCACHE=/cache/go-build CGO_ENABLED=0 go build -o /out/now-go now.go
  '
file "$out/clocktest" "$out/now-go"
