#!/usr/bin/env bash
# Collect a repo's release history from GitHub as JSON, for the release-brief skill.
# Read-only: it makes GET calls only and never comments, labels or edits anything.
#
# Usage: collect.sh --out <dir> [--repo <owner/repo>] [--max-pages <n>]
#
# Writes to <dir>:
#   repo.json        name, default branch, created and pushed dates, description
#   branches.json    branch names
#   tags.json        tag names and commit SHAs
#   releases.json    GitHub releases: tag, name, dates, draft/prerelease, body
#   milestones.json  every milestone (open and closed) with its description and counts
#   pulls.json       merged PRs only: number, title, base, head, merged_at, labels, milestone, body
#   issues.json      issues only (no PRs): number, title, state, state_reason, labels,
#                    milestone, created_at, closed_at, body
#   summary.txt      one line per file with its count
#
# Exit codes: 0 done, 1 bad arguments or an API error, 2 the repo couldn't be read.
#
# Pages with per_page=100&page=N instead of --paginate, which can stop silently after
# the first page in some environments. Uses REST only: GraphQL is blocked in Claude Code
# cloud sessions.
set -euo pipefail

out=""; repo=""; max_pages=50
while (( $# )); do
  case "$1" in
    --out) out="${2:-}"; shift 2 ;;
    --repo) repo="${2:-}"; shift 2 ;;
    --max-pages) max_pages="${2:-}"; shift 2 ;;
    -h|--help) sed -n '2,21p' "$0"; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done
if [[ -z "$out" ]]; then
  echo "Usage: $0 --out <dir> [--repo <owner/repo>] [--max-pages <n>]" >&2
  exit 1
fi
if ! [[ "$max_pages" =~ ^[1-9][0-9]*$ ]]; then
  echo "Error: --max-pages must be a positive number." >&2
  exit 1
fi

if [[ -z "$repo" ]]; then
  url="$(git remote get-url origin 2>/dev/null || true)"
  repo="$(sed -E 's#\.git/?$##; s#/$##; s#.*[/:]([^/:]+/[^/:]+)$#\1#' <<<"$url")"
fi
if ! [[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; then
  echo "Error: couldn't tell which repo to read. Pass --repo <owner/repo>." >&2
  exit 1
fi

mkdir -p "$out"

if ! gh api "repos/$repo" --jq '{full_name, default_branch, created_at, pushed_at, description}' >"$out/repo.json"; then
  echo "Error: couldn't read $repo. Check the name and that gh is signed in (gh auth login)." >&2
  exit 2
fi

# fetch_all <path with no query> <extra query> <jq filter for one page>
# Prints one JSON array holding every page's filtered items. Stops at the first page
# with fewer than 100 raw items, or after --max-pages pages (with a warning).
fetch_all() {
  local path="$1" query="$2" filter="$3" page=1 raw n tmp
  tmp="$(mktemp)"
  while :; do
    raw="$(gh api "$path?${query:+$query&}per_page=100&page=$page")"
    jq -c "$filter" <<<"$raw" >>"$tmp"
    n="$(jq 'length' <<<"$raw")"
    (( n < 100 )) && break
    if (( page >= max_pages )); then
      echo "Warning: stopped $path at $max_pages pages; raise --max-pages for the rest." >&2
      break
    fi
    page=$((page + 1))
  done
  jq -s 'add // []' "$tmp"
  rm -f "$tmp"
}

fetch_all "repos/$repo/branches" "" '[.[] | .name]' >"$out/branches.json"
fetch_all "repos/$repo/tags" "" '[.[] | {name, sha: .commit.sha}]' >"$out/tags.json"
fetch_all "repos/$repo/releases" "" \
  '[.[] | {tag_name, name, draft, prerelease, created_at, published_at, target_commitish, body}]' \
  >"$out/releases.json"
fetch_all "repos/$repo/milestones" "state=all" \
  '[.[] | {number, title, state, description, due_on, created_at, closed_at, open_issues, closed_issues}]' \
  >"$out/milestones.json"
fetch_all "repos/$repo/pulls" "state=closed&sort=created&direction=asc" \
  '[.[] | select(.merged_at != null)
        | {number, title, base: .base.ref, head: .head.ref, merged_at,
           labels: [.labels[].name], milestone: .milestone.title, body}]' \
  >"$out/pulls.json"
fetch_all "repos/$repo/issues" "state=all&sort=created&direction=asc" \
  '[.[] | select(.pull_request == null)
        | {number, title, state, state_reason, labels: [.labels[].name],
           milestone: .milestone.title, created_at, closed_at, body}]' \
  >"$out/issues.json"

{
  echo "repo: $repo"
  for f in branches tags releases milestones pulls issues; do
    echo "$f: $(jq 'length' "$out/$f.json")"
  done
} | tee "$out/summary.txt"
