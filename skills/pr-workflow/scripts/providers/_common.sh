#!/usr/bin/env bash
# Shared code for the non-GitHub providers. Sourced by providers/<host>.sh; don't run it.
#
# Each provider script defines the p_* hooks listed under "Provider hooks" below, then
# calls `dispatch "$@"`. dispatch runs the cmd_* function for the script that routed
# here (post-review, unresolved-threads, reply-thread, wait-for-checks, merge-pr,
# request-copilot-review, vcs), with that script's arguments, output and exit codes, so
# the skill steps are the same on every host.
#
# Provider hooks (each prints JSON or text on stdout, errors on stderr):
#   p_init                         -> set API_BASE and AUTH_HEADER; return 1 if not signed in
#   p_name                         -> "GitLab", "Bitbucket", ...
#   p_default_branch
#   p_find_pr <branch>             -> {"number":N,"url":"..."} or nothing
#   p_create_pr <title> <head> <base> <body-file> <draft:true|false> -> {"number":N,"url":"..."}
#   p_head_sha <pr>
#   p_comments <pr>                -> [{author, body, created_at, url}] (conversation, not code threads)
#   p_retarget <pr> <base>
#   p_replies_since <pr> <iso-time> -> [{path, line, body}]
#   p_post_inline <pr> <sha> <comment-json> <body-markdown> -> returns 1 if rejected
#   p_post_summary <pr> <markdown>  -> prints a URL
#   p_threads <pr> <strict:true|false> -> unresolved threads (exit 3 = incomplete in strict)
#   p_reply <pr> <comment_id> <thread_id> <msg>
#   p_resolve <pr> <comment_id> <thread_id>
#   p_checks <sha> <pr>            -> {"checks":[{"name","state":"pending|success|failure","detail"}],
#                                      "ci_configured": true|false|null}
#   p_merge_state <pr>             -> {state, draft, base, default_branch, head_sha,
#                                      mergeable, changes_requested_by, methods:[...]}
#   p_merge <pr> <sha> <method>    -> prints the merge commit; returns 1 with the reason if
#                                     refused, 2 if accepted but not finished yet
# A hook that a host can't support says so on stderr and returns 1.

PROVIDER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS_DIR="$(cd "$PROVIDER_DIR/.." && pwd)"
# shellcheck disable=SC2034  # API_BASE is set and used by the provider scripts
API_BASE=""; AUTH_HEADER=""
_hdr_file=""
_tmp_dir="$(mktemp -d)"
trap 'rm -rf "$_tmp_dir"' EXIT

tmpfile() { mktemp "$_tmp_dir/x.XXXXXX"; }

# api <METHOD> <url> [json-body-file]: prints the response body. Returns 1 on an HTTP
# error or a network failure, with "HTTP <code>: <message>" on stderr. The token is read
# from a mode-600 file, so it never shows up in the process list.
api() {
  local method="$1" url="$2" data="${3:-}" out code body
  if [[ -z "$_hdr_file" ]]; then
    _hdr_file="$_tmp_dir/auth"
    ( umask 077; printf '%s\n' "$AUTH_HEADER" >"$_hdr_file" )
  fi
  local args=(-sS --max-time 60 -X "$method" -H "@$_hdr_file" -H "Accept: application/json" -w $'\n%{http_code}')
  [[ -n "$data" ]] && args+=(-H "Content-Type: application/json" --data-binary "@$data")
  if ! out="$(curl "${args[@]}" "$url")"; then
    echo "HTTP 000: couldn't reach ${url%%\?*}" >&2
    return 1
  fi
  code="${out##*$'\n'}"; body="${out%$'\n'*}"
  [[ "$out" == *$'\n'* ]] || body=""
  if [[ ! "$code" =~ ^[0-9]+$ ]] || (( code >= 400 || code < 200 )); then
    echo "HTTP $code: $(head -c 300 <<<"$body")" >&2
    return 1
  fi
  printf '%s\n' "$body"
}

# json <jq-args...>: build a JSON body into a temp file and print its path.
json() {
  local f; f="$(tmpfile)"
  jq -n "$@" >"$f" || return 1
  echo "$f"
}

die() { echo "$*" >&2; exit 1; }

# The review header, same wording as the GitHub post-review.sh.
# shellcheck disable=SC2016  # jq program: \( ) must reach jq unexpanded
REVIEW_COMMENT_MD='"**[\(.severity)] \(.title)**\n\n\(.body)"
  + (if (.suggestion // "") != "" then "\n\n```suggestion\n\(.suggestion)\n```" else "" end)'
REVIEW_MARKER='<!-- pr-workflow:senior-review -->'

review_header() {
  local findings="$1" round="$2" reviewer="$3"
  jq -r --arg round "$round" --arg reviewer "$reviewer" '
    def count(s): [.comments[] | select(.severity == s)] | length;
    "## Senior review — round \($round)\n\n"
    + "**Verdict:** \(if .verdict == "approve" then "✅ approve" else "🔁 changes requested" end)"
    + "  ·  \(count("blocker")) blocker, \(count("major")) major, \(count("minor")) minor, \(count("nit")) nit\n\n"
    + (if $reviewer != "" then "**Reviewer:** \($reviewer)\n\n" else "" end)
    + .summary' "$findings"
}

# --- post-review.sh --------------------------------------------------------------------
cmd_post_review() {
  local dry_run=false reviewer="" reviewed_sha="" pos=()
  while (( $# )); do
    case "$1" in
      --dry-run) dry_run=true ;;
      --reviewer) reviewer="${2:?--reviewer needs a label}"; shift ;;
      --sha) reviewed_sha="${2:?--sha needs a commit}"; shift ;;
      *) pos+=("$1") ;;
    esac
    shift
  done
  local pr="${pos[0]:?Usage: post-review.sh <pr-number> <findings.json> [round] [--reviewer label] [--sha commit] [--dry-run]}"
  local findings="${pos[1]:?findings.json path required}" round="${pos[2]:-1}"
  [[ -z "$reviewed_sha" || "$reviewed_sha" =~ ^[0-9a-f]{40}$ ]] \
    || die "Error: --sha must be the full 40-character commit SHA."
  jq -e '.verdict and (.comments | type == "array")' "$findings" >/dev/null \
    || die "Error: $findings is not valid reviewer JSON (needs verdict and comments[])."

  local header n i c md failed=() posted=0
  header="$(review_header "$findings" "$round" "$reviewer")"
  n="$(jq '.comments | length' "$findings")"
  if $dry_run; then
    echo "== $(p_name) review for #$pr =="
    echo "$header"
    jq -r ".comments[] | \"\(.path):\(.line)  \" + ($REVIEW_COMMENT_MD)" "$findings"
    return 0
  fi
  p_init || exit 1
  local sha="${reviewed_sha:-$(p_head_sha "$pr")}" || exit 1
  [[ -n "$sha" ]] || die "Error: couldn't read the head commit of #$pr."

  for (( i = 0; i < n; i++ )); do
    c="$(jq -c ".comments[$i]" "$findings")"
    md="$(jq -r "$REVIEW_COMMENT_MD" <<<"$c")"
    if p_post_inline "$pr" "$sha" "$c" "$md" 2>"$_tmp_dir/err"; then
      posted=$(( posted + 1 ))
    else
      echo "Inline comment on $(jq -r '"\(.path):\(.line)"' <<<"$c") rejected ($(head -c 200 "$_tmp_dir/err")); adding it to the summary instead." >&2
      failed+=("\`$(jq -r '"\(.path):\(.line)"' <<<"$c")\`  $md")
    fi
  done

  local body="$header"
  if (( ${#failed[@]} )); then
    body+=$'\n\n---\n\n'
    local f; for f in "${failed[@]}"; do body+="$f"$'\n\n---\n\n'; done
  fi
  body+=$'\n\n'"$REVIEW_MARKER"
  local url
  url="$(p_post_summary "$pr" "$body")" || die "Error posting the review summary on #$pr."
  if (( ${#failed[@]} )); then
    echo "Posted review: $posted inline comment(s), ${#failed[@]} in the summary: $url"
  else
    echo "Posted review with $posted inline comment(s): $url"
  fi
}

# --- unresolved-threads.sh ---------------------------------------------------------------
cmd_unresolved_threads() {
  local pr="${1:?Usage: unresolved-threads.sh <pr-number> [--strict]}" strict=false
  [[ "${2:-}" == "--strict" ]] && strict=true
  p_init || exit 1
  p_threads "$pr" "$strict"
}

# --- reply-thread.sh ---------------------------------------------------------------------
cmd_reply_thread() {
  local pr="${1:?Usage: reply-thread.sh <pr> <comment_id> <thread_id|-> <message> [--resolve]}"
  local comment="${2:?comment_id required}" thread="${3:?thread_id required (or -)}"
  local msg="${4:?message required}" resolve="${5:-}"
  p_init || exit 1
  p_reply "$pr" "$comment" "$thread" "$msg" || die "Error: reply failed."
  [[ "$resolve" == "--resolve" ]] || exit 0
  if p_resolve "$pr" "$comment" "$thread"; then
    echo "resolved: true"
  else
    echo "Warning: reply posted, but the thread couldn't be resolved automatically. Resolve it on $(p_name)." >&2
  fi
}

# --- request-copilot-review.sh -------------------------------------------------------------
cmd_request_copilot_review() {
  echo "Unavailable: Copilot code review only runs on GitHub, and this repo is on $(p_name). Use the next reviewer in the chain." >&2
  exit 1
}

# --- wait-for-checks.sh --------------------------------------------------------------------
# Same exit codes as the GitHub script: 0 passed or none will run, 1 failed, 2 still
# running at the timeout or unreadable, 3 the head isn't the approved commit.
cmd_wait_for_checks() {
  local pr="" expected_sha="" timeout_min=30
  while (( $# )); do
    case "$1" in
      --sha) expected_sha="${2:?--sha needs the approved commit}"; shift ;;
      --timeout) timeout_min="${2:?--timeout needs minutes}"; shift ;;
      *) pr="$1" ;;
    esac
    shift
  done
  [[ -n "$pr" && -n "$expected_sha" ]] \
    || { echo "Usage: wait-for-checks.sh <pr> --sha <approved-commit> [--timeout minutes]" >&2; exit 2; }
  p_init || exit 2
  local sha
  if ! sha="$(p_head_sha "$pr")" || [[ -z "$sha" || "$sha" == null ]]; then
    echo "Couldn't read the PR head." >&2; exit 2
  fi
  if [[ ! "$expected_sha" =~ ^[0-9a-f]{40}$ ]]; then
    echo "--sha must be the full 40-character commit SHA." >&2; exit 2
  fi
  if [[ "$sha" != "$expected_sha" ]]; then
    echo "The PR head is ${sha:0:7}, not the approved ${expected_sha:0:7}. New commits need a review first." >&2
    exit 3
  fi

  local grace="${CHECKS_GRACE:-180}" start now deadline grace_until api_trouble="" snap total failed pending ci
  start=$(date +%s); deadline=$(( start + timeout_min * 60 )); grace_until=$(( start + grace ))
  echo "Waiting for checks on #$pr at ${sha:0:7} (up to $timeout_min min)..."
  while :; do
    now=$(date +%s)
    if ! snap="$(p_checks "$sha" "$pr" 2>/dev/null)" || ! jq -e '.checks | type == "array"' <<<"$snap" >/dev/null 2>&1; then
      api_trouble="$(p_name)'s checks API couldn't be read"
    else
      api_trouble=""
      total="$(jq '.checks | length' <<<"$snap")"
      if (( total > 0 )); then
        failed="$(jq -r '.checks[] | select(.state == "failure") | "\(.name): \(.detail // "failed")"' <<<"$snap")"
        if [[ -n "$failed" ]]; then
          echo "Checks failed:"
          while IFS= read -r line; do echo "  - $line"; done <<<"$failed"
          exit 1
        fi
        pending="$(jq '[.checks[] | select(.state == "pending")] | length' <<<"$snap")"
        if (( pending == 0 && now >= grace_until )); then
          echo "All $total check(s) passed."
          exit 0
        fi
      elif (( now >= grace_until )); then
        ci="$(jq -r '.ci_configured' <<<"$snap")"
        if [[ "$ci" == "false" ]]; then
          echo "No CI checks configured for this repo."
          exit 0
        elif [[ "$ci" == "null" ]]; then
          api_trouble="$(p_name)'s CI settings couldn't be read"
        elif (( now >= start + 2 * grace )); then
          echo "No checks ran for this commit (CI is configured, but nothing reported for it)."
          exit 0
        fi
      fi
    fi
    if (( now >= deadline )); then
      echo "${api_trouble:-Checks still running} after $timeout_min min." >&2
      exit 2
    fi
    sleep 20
  done
}

# --- merge-pr.sh ---------------------------------------------------------------------------
# Same guards as the GitHub script. Every refusal exits 1 and says why.
cmd_merge_pr() {
  local pr="" method="" expected_sha="" dry_run=false allow_unpinned=false
  while (( $# )); do
    case "$1" in
      --sha) expected_sha="${2:?--sha needs the approved commit}"; shift ;;
      --method) method="${2:?--method needs merge, squash or rebase}"; shift ;;
      --dry-run) dry_run=true ;;
      --allow-unpinned) allow_unpinned=true ;;
      *) pr="$1" ;;
    esac
    shift
  done
  [[ -n "$pr" ]] || die "Usage: merge-pr.sh <pr> --sha <approved-commit> [--method m] [--dry-run]"
  refuse() { echo "Not merging #$pr: $*" >&2; exit 1; }
  $dry_run || [[ -n "$expected_sha" ]] || refuse "pass --sha <the commit the final review approved>."
  [[ -z "$expected_sha" || "$expected_sha" =~ ^[0-9a-f]{40}$ ]] \
    || refuse "--sha must be the full 40-character commit SHA."
  case "$method" in ""|merge|squash|rebase) ;; *) refuse "--method must be merge, squash or rebase." ;; esac
  p_init || refuse "not signed in to $(p_name)."
  export ALLOW_UNPINNED="$allow_unpinned"

  local st
  st="$(p_merge_state "$pr")" || refuse "couldn't read it."
  [[ "$(jq -r .state <<<"$st")" == "open" ]] || refuse "it isn't open."
  [[ "$(jq -r .draft <<<"$st")" == "false" ]] || refuse "it's a draft."
  local base default_branch head_sha
  base="$(jq -r .base <<<"$st")"; default_branch="$(jq -r .default_branch <<<"$st")"
  [[ "$base" == "$default_branch" ]] || refuse "it targets '$base', not '$default_branch'."
  head_sha="$(jq -r .head_sha <<<"$st")"
  if [[ -n "$expected_sha" && "$head_sha" != "$expected_sha" ]]; then
    refuse "the head is now ${head_sha:0:7}, not the approved ${expected_sha:0:7}. New commits need a review first."
  fi

  local threads open_threads
  threads="$("$SCRIPTS_DIR/unresolved-threads.sh" "$pr" --strict)" \
    || refuse "couldn't read all review threads (see the message above)."
  open_threads="$(jq 'length' <<<"$threads" 2>/dev/null || echo "?")"
  [[ "$open_threads" == "0" ]] || refuse "$open_threads review thread(s) are still unresolved."

  local blocking; blocking="$(jq -r '.changes_requested_by // ""' <<<"$st")"
  [[ -z "$blocking" ]] || refuse "changes were requested by: $blocking."

  local state note; state="$(jq -r .mergeable <<<"$st")"; note="$(jq -r '.mergeable_note // ""' <<<"$st")"
  case "$state" in
    clean) ;;
    blocked)  refuse "${note:-branch protection is blocking it (for example, a required approval or check).}" ;;
    dirty)    refuse "it has merge conflicts." ;;
    behind)   refuse "it's behind '$base'; update the branch first." ;;
    unstable) refuse "${note:-some checks are failing or still running.}" ;;
    unpinned) refuse "$note" ;;
    *)        refuse "$(p_name) reports merge state '$state'${note:+ ($note)}." ;;
  esac

  if [[ -z "$method" ]]; then
    local m; for m in merge squash rebase; do
      if jq -e --arg m "$m" '.methods | index($m)' <<<"$st" >/dev/null; then method="$m"; break; fi
    done
    [[ -n "$method" ]] || refuse "the repo allows no merge method."
  elif ! jq -e --arg m "$method" '.methods | index($m)' <<<"$st" >/dev/null; then
    refuse "the repo doesn't allow '$method' merges here."
  fi

  if $dry_run; then
    echo "Would merge #$pr into $base with method '$method' at ${head_sha:0:7}."
    exit 0
  fi
  local out rc=0
  out="$(p_merge "$pr" "$head_sha" "$method" 2>&1)" || rc=$?
  if (( rc == 2 )); then
    echo "Not confirmed: $(p_name) accepted the merge of #$pr but hasn't finished it yet. Check #$pr before reporting it merged. $(head -c 300 <<<"$out")" >&2
    exit 1
  elif (( rc )); then
    refuse "$(p_name) rejected the merge: $(head -c 300 <<<"$out")"
  fi
  echo "Merged #$pr into $base ($method): $out"
}

# --- vcs.sh ----------------------------------------------------------------------------------
cmd_vcs() {
  local sub="${1:-}"; shift || true
  case "$sub" in
    provider) basename "$0" .sh; return 0 ;;
  esac
  p_init || exit 1
  case "$sub" in
    default-branch) p_default_branch ;;
    find-pr) p_find_pr "${1:?find-pr needs a branch}" ;;
    create-pr)
      local title="" head="" base="" body="" draft=false
      while (( $# )); do
        case "$1" in
          --title) title="$2"; shift ;; --head) head="$2"; shift ;;
          --base) base="$2"; shift ;; --body-file) body="$2"; shift ;;
          --draft) draft=true ;;
          *) die "create-pr: unknown option $1" ;;
        esac
        shift
      done
      [[ -n "$title" && -n "$head" && -n "$base" && -f "$body" ]] \
        || die "Usage: vcs.sh create-pr --title T --head BRANCH --base BRANCH --body-file FILE [--draft]"
      p_create_pr "$title" "$head" "$base" "$body" "$draft" ;;
    head-sha) p_head_sha "${1:?head-sha needs a PR number}" ;;
    comments) p_comments "${1:?comments needs a PR number}" ;;
    retarget) p_retarget "${1:?retarget needs a PR number}" "${2:?retarget needs a base branch}" ;;
    replies-since) p_replies_since "${1:?replies-since needs a PR number}" "${2:?replies-since needs a time}" ;;
    *) die "Usage: vcs.sh provider | default-branch | find-pr <branch> | create-pr ... | head-sha <pr> | comments <pr> | retarget <pr> <base> | replies-since <pr> <time>" ;;
  esac
}

dispatch() {
  local cmd="${1:?provider: which command?}"; shift
  case "$cmd" in
    post-review) cmd_post_review "$@" ;;
    unresolved-threads) cmd_unresolved_threads "$@" ;;
    reply-thread) cmd_reply_thread "$@" ;;
    request-copilot-review) cmd_request_copilot_review "$@" ;;
    wait-for-checks) cmd_wait_for_checks "$@" ;;
    merge-pr) cmd_merge_pr "$@" ;;
    vcs) cmd_vcs "$@" ;;
    *) die "$(p_name) provider: '$cmd' isn't supported." ;;
  esac
}
