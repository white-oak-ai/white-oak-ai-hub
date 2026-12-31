#!/usr/bin/env bash
# check-release-issues.sh
# Fails when the repository has open issues that should hold a release.
# Works with GitHub (through gh) and Forgejo/Gitea (through curl).
#
# Usage: check-release-issues.sh [--repo owner/name]
#
# Environment:
#   RELEASE_BLOCKER_LABELS  Comma-separated labels that block a release
#                           (default: bug,user-reported).
#   RELEASE_OVERRIDE        A reason for releasing anyway. Blockers are still listed.
#   RELEASE_OVERRIDE_ACTORS Comma-separated logins allowed to override in CI (when
#                           GITHUB_ACTOR is set). Empty means nobody can.
#   GITHUB_REPOSITORY, GITHUB_SERVER_URL, GH_TOKEN  Set by CI.
#
# Exit codes: 0 no blockers (or overridden), 2 blockers are open,
#             1 the issues could not be read. Treat 1 as "do not release".
set -euo pipefail

die() { echo "check-release-issues: $*" >&2; exit 1; }

repo="${GITHUB_REPOSITORY:-}"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --repo) [[ $# -ge 2 ]] || die "--repo needs a value"; repo="$2"; shift 2 ;;
    -h|--help) sed -n '2,19p' "$0"; exit 0 ;;
    *) die "unknown option: $1" ;;
  esac
done

command -v jq >/dev/null || die "jq is required"

server="${GITHUB_SERVER_URL:-}"
if [[ -z "$repo" || -z "$server" ]]; then
  url="$(git remote get-url origin 2>/dev/null)" || die "no origin remote; pass --repo"
  url="${url%.git}"
  case "$url" in
    *://*) rest="${url#*://}"; rest="${rest#*@}"; host="${rest%%/*}"; slug="${rest#*/}" ;;
    *:*)   rest="${url#*@}"; host="${rest%%:*}"; slug="${rest#*:}" ;;
    *)     die "cannot read origin remote: $url" ;;
  esac
  repo="${repo:-$slug}"
  server="${server:-https://$host}"
fi

# Prints every open issue (pull requests excluded) as one JSON array.
open_issues() {
  local pages page=1 body previous="" token
  if [[ "$server" == "https://github.com" ]]; then
    pages="$(gh api --paginate "repos/$repo/issues?state=open&per_page=100")" || return 1
  else
    token="${GH_TOKEN:-${GITHUB_TOKEN:-}}"
    pages=""
    while :; do
      body="$(curl -sS --max-time 30 ${token:+-H "Authorization: token $token"} \
        -w '\n%{http_code}' \
        "$server/api/v1/repos/$repo/issues?state=open&type=issues&limit=50&page=$page")" || return 1
      [[ "${body##*$'\n'}" == 200 ]] || { echo "HTTP ${body##*$'\n'} from $server" >&2; return 1; }
      body="${body%$'\n'*}"
      [[ "$(jq 'length' <<<"$body")" == 0 ]] && break
      # A repeated page means the server ignores "page", so the list is incomplete.
      [[ "$body" != "$previous" ]] || { echo "$server repeated a page of issues" >&2; return 1; }
      pages+="$body"$'\n'
      previous="$body"
      page=$((page + 1))
    done
  fi
  jq -s 'if all(.[]; type == "array") then add // [] | map(select(.pull_request == null))
         else error("unexpected response") end' <<<"$pages"
}

issues="$(open_issues)" || die "could not read the open issues of $repo"

labels="${RELEASE_BLOCKER_LABELS:-bug,user-reported}"
report="$(jq -r --arg labels "$labels" '
  ($labels | split(",") | map(gsub("^\\s+|\\s+$"; "") | ascii_downcase)) as $block
  | map(. + {blocks: ([.labels[]?.name | ascii_downcase] | any(. as $l | $block | index($l)))})
  | .[] | "\(if .blocks then "BLOCKER" else "open" end)\t#\(.number)\t\(.title)"
' <<<"$issues")" || die "could not parse the issues of $repo"

blockers="$(grep -c '^BLOCKER' <<<"$report" || true)"
others="$(grep -c '^open' <<<"$report" || true)"

echo "Release check for $repo (blocker labels: $labels)"
if [[ "$others" -gt 0 ]]; then
  echo "Other open issues ($others). Check that none is a user-reported problem missing a label:"
  grep '^open' <<<"$report" | cut -f2- | sed 's/^/  /'
fi

if [[ "$blockers" -eq 0 ]]; then
  echo "No open blocker issues."
  exit 0
fi

echo "Open blocker issues ($blockers):"
grep '^BLOCKER' <<<"$report" | cut -f2- | sed 's/^/  /'

if [[ -n "${RELEASE_OVERRIDE:-}" ]]; then
  actor="${GITHUB_ACTOR:-}"
  allowed=",$(tr -d '[:space:]' <<<"${RELEASE_OVERRIDE_ACTORS:-}" | tr '[:upper:]' '[:lower:]'),"
  if [[ -z "$actor" || "$allowed" == *",$(tr '[:upper:]' '[:lower:]' <<<"$actor"),"* ]]; then
    echo "Releasing anyway${actor:+ ($actor)}. Override reason: $RELEASE_OVERRIDE"
    exit 0
  fi
  echo "Override refused: $actor is not listed in RELEASE_OVERRIDE_ACTORS."
fi
echo "Do not release: fix these, or have the owner defer them by removing the blocker label."
exit 2
