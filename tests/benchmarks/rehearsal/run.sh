#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
[[ $# == 2 && $1 == --live ]] || { echo "Pass --live and a dedicated test folder"; exit 2; }
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
swiftc -parse-as-library -default-isolation MainActor -warnings-as-errors \
    rerun/{ScriptStore,ScriptAnalysis,ScriptBreakdown,ScriptPDF,ScriptLayout,ScriptLanguage,ScriptVerification,VoicePreferences,VoiceGeneration,RehearsalListener,CueMatcher,RehearsalSession,RehearsalTrack}.swift \
    tests/benchmarks/rehearsal/LiveRehearsal.swift -o "$out/check"
"$out/check" --live "$2"
