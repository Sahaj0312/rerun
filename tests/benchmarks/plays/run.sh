#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
if [[ ${1-} != --live || $# != 3 ]]; then
    echo "Usage: bash tests/benchmarks/plays/run.sh --live <source-directory> <output-directory>"
    exit 2
fi
src="$2"
out="$3"
mkdir -p "$src" "$out"
for id in 790 844 1513 1756 2542; do
    if [[ ! -f "$src/$id.txt" ]]; then
        curl -fsSL --retry 2 "https://www.gutenberg.org/cache/epub/$id/pg$id.txt" -o "$src/$id.txt"
    fi
done
if [[ ! -f "$src/Earnest.pdf" ]]; then
    curl -fsSL --retry 2 "https://theater.lafayette.edu/wp-content/uploads/sites/59/2018/01/The-Importance-of-Being-Earnest.pdf" -o "$src/Earnest.pdf"
fi
testdir=tests/benchmarks/plays
python3 "$testdir/score.py" "$src" --check-inputs
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
swiftc -parse-as-library -default-isolation MainActor -warnings-as-errors \
    rerun/{ScriptStore,ScriptAnalysis,ScriptBreakdown,ScriptPDF,ScriptLayout,ScriptLanguage,ScriptVerification,VoicePreferences}.swift \
    "$testdir/LiveImport.swift" -o "$build/import"
"$build/import" --live "$out" "$src"/{Earnest.pdf,790.txt,1513.txt,2542.txt,1756.txt}
python3 "$testdir/score.py" "$src" "$out"
