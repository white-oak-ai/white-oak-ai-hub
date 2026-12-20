#!/usr/bin/env bash
# Check that the Claude Code plugin installs every skill in skills/ except
# example-skill, and lists none that don't exist. The list is explicit because
# scanning skills/ would install example-skill too.
set -uo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
market="$root/.claude-plugin/marketplace.json"
manifest="$root/.claude-plugin/plugin.json"

for f in "$market" "$manifest"; do
  jq -e . "$f" >/dev/null || { echo "✗ ${f#"$root"/} is missing or isn't valid JSON"; exit 1; }
done

name="$(jq -r .name "$manifest")"
listed="$(jq -r --arg n "$name" '.plugins[] | select(.name == $n) | .skills[]?' "$market" | sort)"
[[ -n "$listed" ]] || { echo "✗ marketplace.json lists no skills for plugin '$name'"; exit 1; }

actual="$(for d in "$root"/skills/*/; do
  s="$(basename "$d")"
  [[ "$s" == example-skill ]] || echo "./skills/$s"
done | sort)"

fail=0
while read -r s; do
  [[ -n "$s" ]] && { echo "✗ $s isn't in .claude-plugin/marketplace.json. Add it to \"skills\"."; fail=1; }
done < <(comm -13 <(echo "$listed") <(echo "$actual"))
while read -r s; do
  [[ -n "$s" ]] && { echo "✗ marketplace.json lists $s, which shouldn't be installed or doesn't exist."; fail=1; }
done < <(comm -23 <(echo "$listed") <(echo "$actual"))

(( fail )) || echo "✓ plugin '$name' installs $(wc -l <<<"$actual" | tr -d ' ') skills"
exit $fail
