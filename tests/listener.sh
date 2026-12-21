#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
swiftc -parse-as-library -default-isolation MainActor -warnings-as-errors \
    -enable-upcoming-feature MemberImportVisibility \
    rerun/RehearsalListener.swift tests/ListenerChecks.swift -o "$out/check"
"$out/check"
