#!/usr/bin/env bash
# Print one version's section of CHANGELOG.md, without its heading, for use as
# GitHub Release notes. Fails if the section is missing or still undated.
# Usage: ./scripts/release-notes.sh <version>     e.g. 1.0.0 or v1.0.0
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
version="${1:?Usage: $0 <version>}"
version="${version#v}"
changelog="$root/CHANGELOG.md"

[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Error: '$version' isn't MAJOR.MINOR.PATCH." >&2; exit 1; }

heading="$(grep -E "^## \[${version//./\\.}\]" "$changelog" | head -n1 || true)"
[[ -n "$heading" ]] || { echo "Error: CHANGELOG.md has no '## [$version]' section." >&2; exit 1; }
[[ "$heading" =~ \ -\ [0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || { echo "Error: '$heading' needs a release date (YYYY-MM-DD)." >&2; exit 1; }

awk -v h="$heading" '
  $0 == h { on = 1; next }
  on && (/^## \[/ || /^\[[^]]+\]: /) { exit }
  on { print }
' "$changelog" | sed -e '/./,$!d'
