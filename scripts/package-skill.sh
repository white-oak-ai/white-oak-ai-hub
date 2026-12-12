#!/usr/bin/env bash
# Zip one skill (or all of them) for upload to Claude.
# Usage: ./scripts/package-skill.sh <skill-name>   -> dist/<skill-name>.zip
#        ./scripts/package-skill.sh --all          -> one zip per skill in dist/
#
# Claude expects the skill folder itself at the top of the zip
# (my-skill.zip -> my-skill/SKILL.md), not SKILL.md at the root.
#
# Each zip gets a <skill>/VERSION file holding the hub version from the root
# VERSION file, so anyone with a copy can tell which release it came from.
# The skill folder in the repo is never modified: the zip is built from a copy.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$root/dist"

version=""
if [[ -f "$root/VERSION" ]]; then
  version="$(tr -d '[:space:]' < "$root/VERSION")"
fi

package() {
  local name="$1" stage
  [[ -f "$root/skills/$name/SKILL.md" ]] || { echo "Error: skills/$name/SKILL.md not found." >&2; return 1; }
  rm -f "$root/dist/$name.zip"

  stage="$(mktemp -d)"
  cp -R "$root/skills/$name" "$stage/$name"

  # Include setup-environment.sh in the standalone package if not already present.
  if [[ ! -f "$stage/$name/scripts/setup-environment.sh" && -f "$root/scripts/setup-environment.sh" ]]; then
    mkdir -p "$stage/$name/scripts"
    cp "$root/scripts/setup-environment.sh" "$stage/$name/scripts/setup-environment.sh"
    chmod 755 "$stage/$name/scripts/setup-environment.sh"
  fi

  if [[ -n "$version" ]]; then
    echo "$version" > "$stage/$name/VERSION"
  fi

  (cd "$stage" && zip -qr "$root/dist/$name.zip" "$name" -x '*/.gitkeep' '*/.DS_Store' '*/*.local.*')
  rm -rf "$stage"

  echo "Built dist/$name.zip${version:+ (v$version)}"
}

case "${1:-}" in
  "") echo "Usage: $0 <skill-name> | --all" >&2; exit 1 ;;
  --all) for d in "$root"/skills/*/; do package "$(basename "$d")"; done ;;
  *) package "$1" ;;
esac
