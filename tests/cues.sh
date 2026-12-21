#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
swiftc -parse-as-library -default-isolation MainActor -warnings-as-errors \
    rerun/CueMatcher.swift tests/CueMatcherChecks.swift -o "$out/check"
"$out/check"
