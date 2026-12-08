#!/bin/sh
# Virtualization.framework validates a configuration only in a process with its entitlement, so the tests run in a signed copy of SwiftPM's test runner.
set -eu
cd "$(dirname "$0")/../.."
swift build --build-tests
developer=$(xcode-select -p)
runner=.build/tugvm-test-runner
cp "$developer/Toolchains/XcodeDefault.xctoolchain/usr/libexec/swift/pm/swiftpm-testing-helper" "$runner"
codesign --force --sign - --entitlements tugd.entitlements "$runner"
platform="$developer/Platforms/MacOSX.platform/Developer"
DYLD_FRAMEWORK_PATH="$platform/Library/Frameworks" DYLD_LIBRARY_PATH="$platform/usr/lib" \
    "$runner" --test-bundle-path "$PWD/.build/debug/tugvmTests.xctest/Contents/MacOS/tugvmTests" --testing-library swift-testing
