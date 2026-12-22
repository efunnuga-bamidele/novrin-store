#!/bin/bash
# Builds and runs the tests; prints only what failed and the totals.
set -uo pipefail
cd "$(dirname "$0")/.."
out=$(NO_COLOR=1 swift build --build-tests 2>&1) || { echo "$out" | grep -E "^/.*error:" | sort -u | head -40; exit 1; }
echo "$out" | grep -E "warning:" | sort -u
swift test --skip-build "$@" 2>&1 | grep -E "✘|✔ Test run|recorded an issue|error:|↳" 
exit "${PIPESTATUS[0]}"
