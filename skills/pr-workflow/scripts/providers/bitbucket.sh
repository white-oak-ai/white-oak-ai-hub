#!/usr/bin/env bash
# shellcheck disable=SC2016  # jq programs: $names are jq variables, not shell ones
# Bitbucket Cloud for the pr-workflow scripts: pull requests, comments and commit build
# statuses over the 2.0 REST API. Run through the scripts in ../, not directly; see
# _common.sh for the commands. Bitbucket Server/Data Center isn't supported.
#
# Needs one of:
#   BITBUCKET_TOKEN                          a repository, project or workspace access token
#   BITBUCKET_EMAIL + BITBUCKET_API_TOKEN    an Atlassian API token with Bitbucket scopes
#   BITBUCKET_USERNAME + BITBUCKET_APP_PASSWORD   a legacy app password
#
# Limits, compared with GitHub:
#   - A merge can't be pinned to a commit. merge-pr.sh refuses unless given
#     --allow-unpinned, and even then re-reads the head right before merging.
#   - Comments attach to the pull request's current diff, not to a given commit.
#   - Copilot review is GitHub-only.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../_lib.sh
source "$here/../_lib.sh"
# shellcheck source=_common.sh
source "$here/_common.sh"

p_name() { echo Bitbucket; }

REPO_URL=""

p_init() {
  local url path
  if [[ -n "${BITBUCKET_TOKEN:-}" ]]; then
    AUTH_HEADER="Authorization: Bearer $BITBUCKET_TOKEN"
  elif [[ -n "${BITBUCKET_EMAIL:-}" && -n "${BITBUCKET_API_TOKEN:-}" ]]; then
    AUTH_HEADER="Authorization: Basic $(printf '%s:%s' "$BITBUCKET_EMAIL" "$BITBUCKET_API_TOKEN" | base64 | tr -d '\n')"
  elif [[ -n "${BITBUCKET_USERNAME:-}" && -n "${BITBUCKET_APP_PASSWORD:-}" ]]; then
    AUTH_HEADER="Authorization: Basic $(printf '%s:%s' "$BITBUCKET_USERNAME" "$BITBUCKET_APP_PASSWORD" | base64 | tr -d '\n')"
  else
    echo "Not signed in to Bitbucket: set BITBUCKET_TOKEN, or BITBUCKET_EMAIL and BITBUCKET_API_TOKEN." >&2
    return 1
  fi
  url="$(git remote get-url origin 2>/dev/null)" || { echo "No origin remote." >&2; return 1; }
  path="$(sed -E 's#\.git/?$##; s#/$##; s#.*[/:]([^/:]+/[^/:]+)$#\1#' <<<"$url")"
  [[ "$path" =~ ^[^/]+/[^/]+$ ]] || { echo "Can't read workspace/repo from $url." >&2; return 1; }
  API_BASE="${BITBUCKET_API_URL:-https://api.bitbucket.org/2.0}"; API_BASE="${API_BASE%/}"
  REPO_URL="$API_BASE/repositories/$path"
}

# Every page's .values as one array, following .next. Exit 3 if it stopped at the cap.
bb_all() {
  local url="$1" out="[]" chunk pages=0
  [[ "$url" == *\?* ]] && url+="&pagelen=50" || url+="?pagelen=50"
  while [[ -n "$url" ]]; do
    chunk="$(api GET "$url")" || return 1
    out="$(jq -c --argjson c "$chunk" '. + ($c.values // [])' <<<"$out")"
    url="$(jq -r '.next // empty' <<<"$chunk")"
    # Only follow links back to the same API, so the token never goes elsewhere.
    [[ -z "$url" || "$url" == "$API_BASE/"* ]] || { echo "Unexpected next link." >&2; return 1; }
    pages=$(( pages + 1 ))
    (( pages >= 100 )) && [[ -n "$url" ]] && { printf '%s\n' "$out"; return 3; }
  done
  printf '%s\n' "$out"
}

bb_pr() { api GET "$REPO_URL/pullrequests/$1"; }
p_default_branch() { api GET "$REPO_URL" | jq -r .mainbranch.name; }

# The pull request API gives a 12-character hash; expand it to the full 40.
p_head_sha() {
  local short; short="$(bb_pr "$1" | jq -r .source.commit.hash)" || return 1
  api GET "$REPO_URL/commit/$short" | jq -r .hash
}

p_find_pr() {
  local q; q="$(jq -rn --arg b "$1" '"source.branch.name=\"\($b)\" AND state=\"OPEN\"" | @uri')"
  api GET "$REPO_URL/pullrequests?q=$q" | jq -c '.values[0] // empty | {number: .id, url: .links.html.href}'
}

p_create_pr() {
  local f
  f="$(json --arg t "$1" --arg h "$2" --arg b "$3" --rawfile d "$4" --argjson dr "$5" \
        '{title: $t, description: $d, draft: $dr, close_source_branch: false,
          source: {branch: {name: $h}}, destination: {branch: {name: $b}}}')"
  api POST "$REPO_URL/pullrequests" "$f" | jq -c '{number: .id, url: .links.html.href}'
}

# Comments, each with the inline position of the thread it belongs to (root_inline).
bb_comments() {
  bb_all "$REPO_URL/pullrequests/$1/comments" | jq -c '
    (map({key: (.id | tostring), value: .}) | from_entries) as $by
    | def root: if (.parent.id // null) == null then .
                else ($by[(.parent.id | tostring)] // (. + {parent: null})) | root end;
      [.[] | . + {root_id: (root | .id), root_inline: (root | .inline)}]'
}

p_comments() {
  bb_comments "$1" | jq '[.[] | select(.root_inline == null and (.deleted | not))
    | {author: (.user.display_name // .user.nickname), body: .content.raw,
       created_at: .created_on, url: .links.html.href}]'
}

p_retarget() {
  local title f
  title="$(bb_pr "$1" | jq -r .title)" || return 1
  f="$(json --arg t "$title" --arg b "$2" '{title: $t, destination: {branch: {name: $b}}}')"
  api PUT "$REPO_URL/pullrequests/$1" "$f" | jq -r '"Retargeted #\(.id) to \(.destination.branch.name)"'
}

p_replies_since() {
  bb_comments "$1" | jq --arg since "$2" '[.[] | select(.parent != null and .root_inline != null
      and (.deleted | not) and .created_on > $since)
    | {path: .root_inline.path, line: .root_inline.to, body: .content.raw}]'
}

p_post_inline() {
  local pr="$1" sha="$2" c="$3" md="$4" head f
  head="$(p_head_sha "$pr")" || return 1
  # Bitbucket anchors comments to the current diff, so only post inline on that commit.
  [[ "$head" == "$sha" ]] || { echo "the head moved past the reviewed commit" >&2; return 1; }
  f="$(json --argjson c "$c" --arg md "$md" '
    {content: {raw: $md},
     inline: ({path: $c.path, to: $c.line}
              + (if ($c.start_line // null) != null and $c.start_line < $c.line
                 then {start_to: $c.start_line} else {} end))}')"
  api POST "$REPO_URL/pullrequests/$pr/comments" "$f" >/dev/null
}

p_post_summary() {
  local f; f="$(json --arg b "$2" '{content: {raw: $b}}')"
  api POST "$REPO_URL/pullrequests/$1/comments" "$f" | jq -r .links.html.href
}

p_threads() {
  local pr="$1" strict="$2" comments rc=0
  comments="$(bb_comments "$pr")" || rc=$?
  if (( rc == 3 )); then
    echo "Warning: this pull request has too many comments to list them all." >&2
    [[ "$strict" == true ]] && return 3
  elif (( rc )); then
    echo "Error: couldn't read the pull request's comments." >&2; return 2
  fi
  jq '. as $all
    | [.[] | select(.parent == null and .inline != null and (.deleted | not) and .resolution == null)
       | . as $t
       | {thread_id: (.id | tostring), comment_id: .id, path: .inline.path,
          line: (.inline.to // .inline.from), outdated: (.inline.outdated // false),
          author: (.user.display_name // .user.nickname), body: .content.raw,
          replies: [$all[] | select(.root_id == $t.id and .id != $t.id and (.deleted | not))
                    | {author: (.user.display_name // .user.nickname), body: .content.raw}],
          url: .links.html.href, resolved: false}]' <<<"$comments"
}

p_reply() {
  local f; f="$(json --arg b "$4" --argjson p "$2" '{content: {raw: $b}, parent: {id: $p}}')"
  api POST "$REPO_URL/pullrequests/$1/comments" "$f" | jq -r '"replied: \(.links.html.href)"'
}

p_resolve() { api POST "$REPO_URL/pullrequests/$1/comments/$2/resolve" >/dev/null; }

bb_statuses() {
  bb_all "$REPO_URL/commit/$1/statuses" | jq -c '[.[] | {name: (.name // .key), detail: .state,
    state: (if .state == "SUCCESSFUL" then "success"
            elif .state == "FAILED" or .state == "STOPPED" then "failure"
            else "pending" end)}]'
}

p_checks() {
  local checks ci=true cfg
  checks="$(bb_statuses "$1")" || return 1
  if [[ "$checks" == "[]" ]]; then
    if cfg="$(api GET "$REPO_URL/pipelines_config" 2>"$_tmp_dir/cfg.err")"; then
      [[ "$(jq -r '.enabled // false' <<<"$cfg")" == true ]] || ci=false
    elif grep -q "HTTP 404" "$_tmp_dir/cfg.err"; then
      ci=false   # Pipelines was never set up, and no external CI has reported.
    else
      ci=null
    fi
  fi
  jq -cn --argjson c "$checks" --argjson ci "$ci" '{ci_configured: $ci, checks: $c}'
}

p_merge_state() {
  local pr="$1" p repo head checks diffstat conflict=false
  p="$(bb_pr "$pr")" || return 1
  repo="$(api GET "$REPO_URL")" || return 1
  head="$(api GET "$REPO_URL/commit/$(jq -r .source.commit.hash <<<"$p")" | jq -r .hash)" || return 1
  checks="$(bb_statuses "$head")" || return 1
  if diffstat="$(bb_all "$REPO_URL/pullrequests/$pr/diffstat" 2>/dev/null)"; then
    jq -e 'any(.[]; (.status // "") | test("conflict"))' <<<"$diffstat" >/dev/null && conflict=true
  fi
  jq -n --argjson p "$p" --argjson repo "$repo" --arg head "$head" --argjson checks "$checks" \
        --argjson conflict "$conflict" --arg unpinned_ok "${ALLOW_UNPINNED:-false}" '
    ($p.destination.branch.merge_strategies // ["merge_commit", "squash"]) as $ms
    | {state: (if $p.state == "OPEN" then "open" else ($p.state | ascii_downcase) end),
       draft: ($p.draft // false), base: $p.destination.branch.name,
       default_branch: $repo.mainbranch.name, head_sha: $head,
       changes_requested_by: ([$p.participants[]? | select(.state == "changes_requested")
                               | .user.display_name // .user.nickname] | join(", ")),
       methods: ([if ($ms | index("merge_commit")) then "merge" else empty end,
                  if ($ms | index("squash")) then "squash" else empty end,
                  if ($ms | index("rebase_fast_forward")) then "rebase" else empty end]),
       mergeable: (if $conflict then "dirty"
                   elif any($checks[]; .state == "failure") then "unstable"
                   elif any($checks[]; .state == "pending") then "unstable"
                   elif $unpinned_ok != "true" then "unpinned"
                   else "clean" end),
       mergeable_note: (if $conflict then ""
                        elif any($checks[]; .state != "success") then "some build statuses are failing or still running."
                        else "Bitbucket Cloud can'\''t pin a merge to the reviewed commit, so a push after the review could be merged unreviewed. Merge it on Bitbucket yourself, or pass --allow-unpinned if you'\''ve agreed to merge Bitbucket pull requests without a pinned commit." end)}'
}

p_merge() {
  local pr="$1" sha="$2" method="$3" head strategy f out
  case "$method" in merge) strategy=merge_commit ;; squash) strategy=squash ;; rebase) strategy=rebase_fast_forward ;; esac
  # No pinned merge: re-read the head immediately before merging to keep the gap small.
  head="$(p_head_sha "$pr")" || return 1
  [[ "$head" == "$sha" ]] || { echo "the head moved to ${head:0:7} after the checks" >&2; return 1; }
  f="$(json --arg s "$strategy" '{type: "pullrequest_merge_parameters", merge_strategy: $s, close_source_branch: false}')"
  out="$(api POST "$REPO_URL/pullrequests/$pr/merge" "$f")" || return 1
  # A 202 (slow merge or merge queue) finishes in the background: re-read the PR.
  for _ in 1 2 3 4 5 6; do
    [[ "$(jq -r '.state // empty' <<<"$out")" == MERGED ]] && break
    sleep 5
    out="$(bb_pr "$pr")" || return 1
  done
  if [[ "$(jq -r '.state // empty' <<<"$out")" != MERGED ]]; then
    echo "Bitbucket is still merging it in the background or has queued it (merge queue)." >&2
    return 2
  fi
  jq -r '.merge_commit.hash[0:7]' <<<"$out"
}

dispatch "$@"
