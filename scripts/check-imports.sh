#!/bin/sh
set -eu

check_forbidden() {
    label=$1
    pattern=$2
    shift 2
    if find "$@" -name '*.swift' -exec grep -nE "^[[:space:]]*(@[[:alnum:]_]+[[:space:]]+)*((public|package|internal|fileprivate|private)[[:space:]]+)?import[[:space:]]+((typealias|struct|class|enum|protocol|let|var|func)[[:space:]]+)?(${pattern})([[:space:].;]|$)" {} +; then
        echo "Forbidden import in ${label}" >&2
        exit 1
    fi
}

check_forbidden "ADCore/ADLicense/Tests (no UI imports)" "AppKit|SwiftUI|Quartz|QuartzCore" Sources/ADCore Sources/ADLicense Sources/ADLicenseSigner Tests/ADCoreTests Tests/ADLicenseTests
check_forbidden "ADLicense (must not import signing code)" "ADLicenseSigner" Sources/ADLicense
