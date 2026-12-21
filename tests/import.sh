#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
swiftc -parse-as-library -default-isolation MainActor -warnings-as-errors \
    rerun/{ScriptStore,ScriptAnalysis,ScriptBreakdown,ScriptPDF,ScriptLayout,ScriptLanguage,ScriptVerification,VoicePreferences}.swift tests/ScriptImportChecks.swift tests/LanguageChecks.swift tests/VerificationChecks.swift -o "$out/check"
"$out/check"
