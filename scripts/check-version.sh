#!/usr/bin/env bash
# Check that VERSION holds MAJOR.MINOR.PATCH and that CHANGELOG.md has an
# [Unreleased] section and a dated section for that version.
set -uo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
[[ -f "$root/VERSION" ]] || { echo "✗ VERSION file is missing"; exit 1; }
version="$(tr -d '[:space:]' < "$root/VERSION")"

[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "✗ VERSION '$version' isn't MAJOR.MINOR.PATCH"; exit 1; }
grep -qx '## \[Unreleased\]' "$root/CHANGELOG.md" || { echo "✗ CHANGELOG.md has no '## [Unreleased]' section"; exit 1; }
"$root/scripts/release-notes.sh" "$version" >/dev/null || { echo "✗ CHANGELOG.md doesn't match VERSION $version"; exit 1; }

echo "✓ VERSION $version matches CHANGELOG.md"
