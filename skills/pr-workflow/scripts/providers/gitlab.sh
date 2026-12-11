#!/usr/bin/env bash
# shellcheck disable=SC2016  # jq programs: $names are jq variables, not shell ones
# GitLab (gitlab.com and self-managed) for the pr-workflow scripts: merge requests,
# discussions and pipelines over the REST API v4. Run through the scripts in ../, not
# directly; see _common.sh for the commands.
#
# Needs: GITLAB_TOKEN (or GL_TOKEN), a personal, project or group access token with the
# api scope. GITLAB_API_URL overrides the API address (default https://<host>/api/v4).
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../_lib.sh
source "$here/../_lib.sh"
# shellcheck source=_common.sh
source "$here/_common.sh"

p_name() { echo GitLab; }

PROJECT=""   # URL-encoded project path, e.g. group%2Fsub%2Fproject
MR_URL=""    # .../projects/<p>/merge_requests

p_init() {
  local tok="${GITLAB_TOKEN:-${GL_TOKEN:-}}" url rest host path web
  [[ -n "$tok" ]] || { echo "Not signed in to GitLab: set GITLAB_TOKEN to an access token with the api scope." >&2; return 1; }
  AUTH_HEADER="PRIVATE-TOKEN: $tok"
  url="$(git remote get-url origin 2>/dev/null)" || { echo "No origin remote." >&2; return 1; }
  if [[ "$url" == http://* || "$url" == https://* ]]; then
    rest="${url#*://}"; host="${rest%%/*}"; host="${host##*@}"; path="${rest#*/}"
    # Always https, even for an http:// remote, so the token is never sent in the clear.
    # Set GITLAB_API_URL explicitly to use anything else.
    web="https://$host"
  elif [[ "$url" == ssh://* ]]; then
    rest="${url#ssh://}"; host="${rest%%/*}"; host="${host##*@}"; host="${host%%:*}"; path="${rest#*/}"
    web="https://$host"
  else
    host="${url%%:*}"; host="${host##*@}"; path="${url#*:}"; web="https://$host"
  fi
  path="${path%/}"; path="${path%.git}"
  API_BASE="${GITLAB_API_URL:-$web/api/v4}"; API_BASE="${API_BASE%/}"
  PROJECT="$(jq -rn --arg p "$path" '$p | @uri')"
  MR_URL="$API_BASE/projects/$PROJECT/merge_requests"
}

# All pages of a list endpoint as one array. Exit 3 if it stopped at the page cap.
gl_all() {
  local url="$1" sep="?" page=1 out="[]" chunk
  [[ "$url" == *\?* ]] && sep="&"
  while :; do
    chunk="$(api GET "$url${sep}per_page=100&page=$page")" || return 1
    out="$(jq -c --argjson c "$chunk" '. + $c' <<<"$out")"
    (( $(jq length <<<"$chunk") < 100 )) && break
    page=$(( page + 1 ))
    (( page > 50 )) && { printf '%s\n' "$out"; return 3; }
  done
  printf '%s\n' "$out"
}

gl_mr() { api GET "$MR_URL/$1"; }
p_default_branch() { api GET "$API_BASE/projects/$PROJECT" | jq -r .default_branch; }
p_head_sha() { gl_mr "$1" | jq -r .sha; }

p_find_pr() {
  local b; b="$(jq -rn --arg b "$1" '$b | @uri')"
  api GET "$MR_URL?state=opened&source_branch=$b" | jq -c 'if length > 0 then .[0] | {number: .iid, url: .web_url} else empty end'
}

p_create_pr() {
  local title="$1" head="$2" base="$3" body="$4" draft="$5" f
  [[ "$draft" == true ]] && title="Draft: $title"
  f="$(json --arg t "$title" --arg h "$head" --arg b "$base" --rawfile d "$body" \
        '{title: $t, source_branch: $h, target_branch: $b, description: $d}')"
  api POST "$MR_URL" "$f" | jq -c '{number: .iid, url: .web_url}'
}

p_comments() {
  local web; web="$(gl_mr "$1" | jq -r .web_url)" || return 1
  gl_all "$MR_URL/$1/notes?sort=asc" | jq --arg web "$web" \
    '[.[] | select((.system | not) and .type == null)
          | {author: .author.username, body, created_at, url: "\($web)#note_\(.id)"}]'
}

p_retarget() {
  local f; f="$(json --arg b "$2" '{target_branch: $b}')"
  api PUT "$MR_URL/$1" "$f" | jq -r '"Retargeted !\(.iid) to \(.target_branch)"'
}

p_replies_since() {
  gl_all "$MR_URL/$1/discussions" | jq --arg since "$2" '
    [.[] | select(.individual_note | not) | .notes[0].position as $pos
     | .notes[1:][] | select((.system | not) and .created_at > $since)
     | {path: ($pos.new_path // null), line: ($pos.new_line // $pos.old_line // null), body}]'
}

# The MR version (diff) whose head is the reviewed commit, cached per run.
gl_version() {
  local pr="$1" sha="$2" f="$_tmp_dir/versions-$1"
  [[ -s "$f" ]] || api GET "$MR_URL/$pr/versions" >"$f" || return 1
  jq -ce --arg sha "$sha" 'map(select(.head_commit_sha == $sha)) | .[0] // empty' "$f"
}

p_post_inline() {
  local pr="$1" sha="$2" c="$3" md="$4" v f
  v="$(gl_version "$pr" "$sha")" || { echo "commit ${sha:0:7} isn't a version of !$pr" >&2; return 1; }
  f="$(json --argjson v "$v" --argjson c "$c" --arg md "$md" '
    {body: $md,
     position: {position_type: "text", base_sha: $v.base_commit_sha, start_sha: $v.start_commit_sha,
                head_sha: $v.head_commit_sha, new_path: $c.path, old_path: $c.path, new_line: $c.line}}')"
  api POST "$MR_URL/$pr/discussions" "$f" >/dev/null
}

p_post_summary() {
  local pr="$1" body="$2" f web note
  f="$(json --arg b "$body" '{body: $b}')"
  note="$(api POST "$MR_URL/$pr/notes" "$f")" || return 1
  web="$(gl_mr "$pr" | jq -r .web_url)"
  echo "$web#note_$(jq -r .id <<<"$note")"
}

p_threads() {
  local pr="$1" strict="$2" mr discussions rc=0
  mr="$(gl_mr "$pr")" || { echo "Error: couldn't read !$pr." >&2; return 2; }
  discussions="$(gl_all "$MR_URL/$pr/discussions")" || rc=$?
  if (( rc == 3 )); then
    echo "Warning: this MR has more than 5,000 threads; some aren't listed." >&2
    [[ "$strict" == true ]] && return 3
  elif (( rc )); then
    echo "Error: couldn't read the MR's discussions." >&2; return 2
  fi
  jq --argjson mr "$mr" '
    [.[] | select(any(.notes[]; .resolvable and (.resolved | not)))
     | .notes as $n | ($n[0].position // {}) as $pos
     | {thread_id: .id, comment_id: $n[0].id,
        path: ($pos.new_path // null), line: ($pos.new_line // $pos.old_line // null),
        outdated: (($pos.head_sha // $mr.sha) != $mr.sha),
        author: $n[0].author.username, body: $n[0].body,
        replies: [$n[1:][] | select(.system | not) | {author: .author.username, body}],
        url: "\($mr.web_url)#note_\($n[0].id)", resolved: false}]' <<<"$discussions"
}

gl_discussion_of() {
  local pr="$1" note="$2" thread="$3"
  if [[ "$thread" != "-" ]]; then echo "$thread"; return 0; fi
  gl_all "$MR_URL/$pr/discussions" \
    | jq -re --argjson n "$note" 'map(select(any(.notes[]; .id == $n))) | .[0].id // empty'
}

p_reply() {
  local pr="$1" note="$2" thread="$3" msg="$4" did f out web
  did="$(gl_discussion_of "$pr" "$note" "$thread")" || { echo "Error: no thread holds note $note." >&2; return 1; }
  f="$(json --arg b "$msg" '{body: $b}')"
  out="$(api POST "$MR_URL/$pr/discussions/$did/notes" "$f")" || return 1
  web="$(gl_mr "$pr" | jq -r .web_url)"
  echo "replied: $web#note_$(jq -r .id <<<"$out")"
}

p_resolve() {
  local pr="$1" note="$2" thread="$3" did
  did="$(gl_discussion_of "$pr" "$note" "$thread")" || return 1
  api PUT "$MR_URL/$pr/discussions/$did?resolved=true" >/dev/null
}

# The MR's merged-results pipeline for the reviewed commit, if there is one: its merge
# commit has the reviewed commit as a parent. Its jobs never show up on the reviewed
# commit's own statuses. (A pipeline on the reviewed commit itself is already in them.)
gl_merged_results_pipeline() {
  local pr="$1" sha="$2" pipe psha parents
  pipe="$(gl_mr "$pr" | jq -c '.head_pipeline // empty')" || return 1
  [[ -n "$pipe" ]] || return 0
  psha="$(jq -r .sha <<<"$pipe")"
  [[ "$psha" != "$sha" ]] || return 0
  parents="$(api GET "$API_BASE/projects/$PROJECT/repository/commits/$psha" | jq -c '.parent_ids // []')" || return 1
  jq -e --arg s "$sha" 'index($s) != null' <<<"$parents" >/dev/null || return 0
  jq -r .id <<<"$pipe"
}

p_checks() {
  local sha="$1" pr="$2" statuses ci=true pid pipes jobs bridges
  statuses="$(gl_all "$API_BASE/projects/$PROJECT/repository/commits/$sha/statuses")" || return 1
  # Merged-results pipelines run on a temporary merge commit, so add their jobs and
  # trigger (bridge) jobs; /jobs alone leaves the bridges out.
  pid="$(gl_merged_results_pipeline "$pr" "$sha")" || return 1
  if [[ -n "$pid" ]]; then
    jobs="$(gl_all "$API_BASE/projects/$PROJECT/pipelines/$pid/jobs")" || return 1
    bridges="$(gl_all "$API_BASE/projects/$PROJECT/pipelines/$pid/bridges")" || return 1
    statuses="$(jq -c --argjson j "$jobs" --argjson b "$bridges" '. + $j + $b' <<<"$statuses")"
  fi
  if [[ "$(jq length <<<"$statuses")" == 0 ]]; then
    if pipes="$(api GET "$API_BASE/projects/$PROJECT/pipelines?per_page=1" 2>/dev/null)"; then
      [[ "$(jq length <<<"$pipes")" == 0 ]] && ci=false
    else
      ci=null
    fi
  fi
  jq -c --argjson ci "$ci" '{ci_configured: $ci, checks: [.[] | {name, detail: .status,
    state: (if .status == "success" or .status == "skipped" then "success"
            elif .status == "failed" then (if .allow_failure then "success" else "failure" end)
            elif .status == "canceled" then "failure"
            elif .status == "manual" and .allow_failure then "success"
            else "pending" end)}]}' <<<"$statuses"
}

p_merge_state() {
  local pr="$1" mr project reviewers ds checks
  for _ in 1 2 3 4 5 6; do
    mr="$(gl_mr "$pr")" || return 1
    ds="$(jq -r '.detailed_merge_status // .merge_status' <<<"$mr")"
    [[ "$ds" =~ ^(checking|unchecked|preparing|approvals_syncing|cannot_be_merged_recheck)$ ]] || break
    sleep 5
  done
  project="$(api GET "$API_BASE/projects/$PROJECT")" || return 1
  reviewers="$(api GET "$MR_URL/$pr/reviewers")" || return 1
  checks="$(p_checks "$(jq -r .sha <<<"$mr")" "$pr" | jq -c .checks)" || return 1
  jq -n --argjson mr "$mr" --argjson p "$project" --argjson r "$reviewers" --argjson checks "$checks" '
    ($mr.detailed_merge_status // "unknown (GitLab 15.6 or later is needed)") as $ds
    | {state: (if $mr.state == "opened" then "open" else $mr.state end),
       draft: ($mr.draft // $mr.work_in_progress // false),
       base: $mr.target_branch, default_branch: $p.default_branch, head_sha: $mr.sha,
       changes_requested_by: ([$r[] | select(.state == "requested_changes") | .user.username] | join(", ")),
       methods: (["merge"] + (if $p.squash_option == "never" then [] else ["squash"] end)),
       mergeable: (if $ds == "conflict" then "dirty"
                   elif $ds == "need_rebase" then "behind"
                   elif ($ds | IN("ci_must_pass", "ci_still_running", "status_checks_must_pass", "commits_status")) then "unstable"
                   elif $ds == "draft_status" or $ds == "not_open" then $ds
                   elif $ds != "mergeable" then "blocked"
                   elif any($checks[]; .state != "success") then "unstable"
                   else "clean" end),
       mergeable_note: (if $ds != "mergeable" then "GitLab says it cannot merge yet (\($ds))"
                        elif any($checks[]; .state != "success") then "some pipeline jobs are failing or still running."
                        else "" end)}'
}

p_merge() {
  local pr="$1" sha="$2" method="$3" f out
  f="$(json --arg sha "$sha" --argjson sq "$([[ "$method" == squash ]] && echo true || echo false)" \
        '{sha: $sha, squash: $sq, should_remove_source_branch: false}')"
  out="$(api PUT "$MR_URL/$pr/merge" "$f")" || return 1
  if [[ "$(jq -r .state <<<"$out")" != merged ]]; then
    echo "The MR is '$(jq -r .state <<<"$out")'." >&2
    return 2
  fi
  jq -r '(.merge_commit_sha // .squash_commit_sha // .sha)[0:7]' <<<"$out"
}

dispatch "$@"
