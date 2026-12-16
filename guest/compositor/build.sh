#!/bin/sh
# tug-compositor and xwayland-xdg-shell, the guest end of app windows, as static aarch64 binaries. smithay is
# patched so Xwayland can start on a socket the session already listens on.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
context=${BUILD_CONTEXT:-orbstack}
smithay=smithay-0.7.0
mkdir -p "$root/build/guest"

rm -rf "$root/build/$smithay"
curl -fsSL "https://static.crates.io/crates/smithay/$smithay.crate" | tar -xz -C "$root/build"
for patch in "$here"/patches/*.patch; do patch -s -p1 -d "$root/build/$smithay" < "$patch"; done

docker --context "$context" run --rm --name "${BUILD_NAME:-tugbuild-compositor}" --sysctl net.ipv6.conf.all.disable_ipv6=1 \
  -v "$root":/src:ro \
  -v tugbuild-cargo:/usr/local/cargo/registry \
  -v tugbuild-cache:/cache \
  -v "$root/build/guest":/out \
  -w /src/guest/compositor \
  rust:1.88-alpine sh -euc '
    apk add -q musl-dev libxkbcommon-dev libxkbcommon-static pkgconf
    export CARGO_TARGET_DIR=/cache/compositor PKG_CONFIG_ALL_STATIC=1
    cargo build -q --locked --release --target aarch64-unknown-linux-musl
    for binary in tug-compositor xwayland-xdg-shell; do
      install -m 755 -s $CARGO_TARGET_DIR/aarch64-unknown-linux-musl/release/$binary /out/
    done
  '
echo "compositor -> build/guest/tug-compositor, build/guest/xwayland-xdg-shell"
