#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

scripts/check-imports.sh

mkdir -p .build/clang-module-cache .build/swiftpm-module-cache
export CLANG_MODULE_CACHE_PATH="$PWD/.build/clang-module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/swiftpm-module-cache"

SWIFTPM_FLAGS="--cache-path $PWD/.build/swiftpm-cache --config-path $PWD/.build/swiftpm-config --security-path $PWD/.build/swiftpm-security --build-system native --disable-sandbox"

# shellcheck disable=SC2086
swift build $SWIFTPM_FLAGS
# shellcheck disable=SC2086
swift build $SWIFTPM_FLAGS -c release -debug-info-format none

# Native SwiftPM on Command Line Tools needs the bundled Testing framework path.
toolchain=$(dirname "$(xcrun --find swift)")/../..
testing_frameworks="$toolchain/Library/Developer/Frameworks"
testing_plugin="$(xcrun --find swift | xargs dirname)/../lib/swift/host/plugins/testing/libTestingMacros.dylib"
TEST_EXTRA="-Xswiftc -F -Xswiftc $testing_frameworks -Xlinker -rpath -Xlinker $testing_frameworks -Xswiftc -load-plugin-library -Xswiftc $testing_plugin"

# shellcheck disable=SC2086
swift test $SWIFTPM_FLAGS $TEST_EXTRA
