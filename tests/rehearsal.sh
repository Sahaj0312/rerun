#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
swiftc -parse-as-library -default-isolation MainActor -warnings-as-errors \
    -enable-upcoming-feature MemberImportVisibility \
    rerun/{ScriptStore,ScriptAnalysis,ScriptBreakdown,ScriptPDF,ScriptLayout,ScriptLanguage,ScriptVerification,VoicePreferences,VoiceGeneration,CueMatcher,RehearsalTrack,RehearsalListener,RehearsalSession}.swift \
    tests/RehearsalChecks.swift -o "$out/check"
"$out/check"
