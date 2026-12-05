#!/bin/sh
set -eu
project=$(cd "$(dirname "$0")/.." && pwd)
checks=$(mktemp -d "${TMPDIR:-/tmp}/polarwerte-checks.XXXXXX")
trap 'rm -rf "$checks"' EXIT
swiftc -module-cache-path "$checks/cache" -swift-version 5 \
    "$project/Sources/PolestarProfile.swift" "$project/Sources/SessionTelemetry.swift" "$project/Tests/ProfileChecks.swift" -o "$checks/check-profile"
"$checks/check-profile"
