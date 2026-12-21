#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
swiftc -parse-as-library -default-isolation MainActor -warnings-as-errors \
    rerun/RehearsalProfile.swift tests/ProfileChecks.swift -o "$out/check"
TZ=America/New_York "$out/check"
TZ=Asia/Dubai "$out/check"
