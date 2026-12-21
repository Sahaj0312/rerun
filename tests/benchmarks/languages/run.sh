#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
if [[ ${1-} != --live || $# != 3 ]]; then
    echo "Usage: bash tests/benchmarks/languages/run.sh --live <source-directory> <output-directory>"
    exit 2
fi
src="$2"
out="$3"
mkdir -p "$src" "$out"
for id in 6318 67726; do
    if [[ ! -f "$src/$id.txt" ]]; then
        curl -fsSL --retry 2 "https://www.gutenberg.org/cache/epub/$id/pg$id.txt" -o "$src/$id.txt"
    fi
done
testdir=tests/benchmarks/languages
python3 "$testdir/score.py" "$src"
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
swiftc -parse-as-library -default-isolation MainActor -warnings-as-errors \
    rerun/{ScriptStore,ScriptAnalysis,ScriptBreakdown,ScriptPDF,ScriptLayout,ScriptLanguage,ScriptVerification,VoicePreferences}.swift \
    tests/benchmarks/plays/LiveImport.swift -o "$build/import"
"$build/import" --live "$out" "$src"/{6318.txt,67726.txt}
python3 "$testdir/score.py" "$src" "$out"
