#!/usr/bin/env bash
# Count test functions at a git ref, for the release-brief skill's test-count line.
# Read-only: it uses `git grep` on the ref and changes nothing.
#
# Usage: count-tests.sh [<ref>]      (default: HEAD; fetch the ref first if it's remote)
#
# Prints JSON: {"ref", "unit", "ui", "by_language": {"<lang>": {"unit", "ui"}}}.
# A test counts as UI when its file path looks like a UI or end-to-end suite
# (UITests, androidTest, e2e, playwright, cypress). Counts are of test functions
# matched by pattern, not of tests run, so report them as approximate.
#
# Exit codes: 0 done, 1 not a git repo or the ref doesn't exist.
set -euo pipefail

ref="${1:-HEAD}"
if ! git rev-parse --verify --quiet "$ref^{commit}" >/dev/null; then
  echo "Error: $ref isn't a commit in this repo. Fetch it first, for example: git fetch origin <branch>" >&2
  exit 1
fi

ui_paths='(UITests|UITest|androidTest|/e2e/|^e2e/|playwright|cypress)'

# count <language> <extended regex> <pathspec>...
# Prints "<language> <ui|unit> <count>" for every file with a match.
count() {
  local lang="$1" pattern="$2"; shift 2
  git grep -c -E "$pattern" "$ref" -- "$@" 2>/dev/null \
    | awk -v lang="$lang" -v ui="$ui_paths" '{
        n = $0; sub(/.*:/, "", n)
        path = $0; sub(/:[0-9]+$/, "", path); sub(/^[^:]*:/, "", path)
        kind = (path ~ ui) ? "ui" : "unit"
        print lang, kind, n
      }' || true
}

{
  # XCTest methods and Swift Testing @Test functions.
  count swift '^[[:space:]]*((@MainActor|@objc|override|final|private|public|internal)[[:space:]]+)*func[[:space:]]+test[A-Za-z0-9_]*[[:space:]]*\(' '*.swift'
  count swift '^[[:space:]]*@Test([[:space:](]|$)' '*.swift'
  # Kotlin and Java (JUnit).
  count kotlin '@Test([[:space:](]|$)' '*.kt'
  count java '@Test([[:space:](]|$)' '*.java'
  # JavaScript and TypeScript test files (Jest, Vitest, Mocha, Playwright, Cypress).
  count js '(^|[^A-Za-z0-9_.])(it|test)(\.(only|each[^(]*))?[[:space:]]*\(' \
    '*.test.js' '*.test.jsx' '*.test.ts' '*.test.tsx' '*.spec.js' '*.spec.jsx' '*.spec.ts' '*.spec.tsx' \
    '*.test.mjs' '*.spec.mjs' '*.cy.js' '*.cy.ts'
  # Python (pytest and unittest).
  count python '^[[:space:]]*(async[[:space:]]+)?def[[:space:]]+test_' '*.py'
  # Go.
  count go '^func[[:space:]]+Test[A-Z_]' '*_test.go'
} | jq -R -s --arg ref "$ref" '
    [split("\n")[] | select(length > 0) | split(" ") | {lang: .[0], kind: .[1], n: (.[2] | tonumber)}]
    | {ref: $ref,
       unit: (map(select(.kind == "unit") | .n) | add // 0),
       ui: (map(select(.kind == "ui") | .n) | add // 0),
       by_language: (group_by(.lang) | map({key: .[0].lang, value: {
         unit: (map(select(.kind == "unit") | .n) | add // 0),
         ui: (map(select(.kind == "ui") | .n) | add // 0)}}) | from_entries)}'
