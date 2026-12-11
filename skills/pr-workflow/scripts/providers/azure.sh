#!/usr/bin/env bash
# shellcheck disable=SC2016  # jq programs: $names are jq variables, not shell ones
# Azure DevOps (dev.azure.com and *.visualstudio.com) for the pr-workflow scripts: pull
# requests, comment threads, statuses and branch policies over the REST API 7.1. Run
# through the scripts in ../, not directly; see _common.sh for the commands. Azure DevOps
# Server (on-premises) isn't supported.
#
# Needs one of:
#   AZURE_DEVOPS_EXT_PAT (or AZURE_DEVOPS_PAT)   a personal access token with Code (read &
#                                               write) and Build (read) scopes; checks
#                                               read pipeline runs, so Build is required
#   AZURE_DEVOPS_TOKEN (or SYSTEM_ACCESSTOKEN)  a Microsoft Entra / pipeline bearer token
#
# Limits, compared with GitHub:
#   - Copilot review is GitHub-only.
#   - The merge strategies a branch policy allows aren't read up front; Azure refuses a
#     strategy it doesn't allow, and merge-pr.sh reports that.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../_lib.sh
source "$here/../_lib.sh"
# shellcheck source=_common.sh
source "$here/_common.sh"

p_name() { echo "Azure DevOps"; }

V="api-version=7.1"
ORG_URL=""; PROJECT=""; REPO=""; GIT=""; WEB=""

p_init() {
  local url org="" rest
  if [[ -n "${AZURE_DEVOPS_EXT_PAT:-${AZURE_DEVOPS_PAT:-}}" ]]; then
    AUTH_HEADER="Authorization: Basic $(printf ':%s' "${AZURE_DEVOPS_EXT_PAT:-${AZURE_DEVOPS_PAT:-}}" | base64 | tr -d '\n')"
  elif [[ -n "${AZURE_DEVOPS_TOKEN:-${SYSTEM_ACCESSTOKEN:-}}" ]]; then
    AUTH_HEADER="Authorization: Bearer ${AZURE_DEVOPS_TOKEN:-${SYSTEM_ACCESSTOKEN:-}}"
  else
    echo "Not signed in to Azure DevOps: set AZURE_DEVOPS_EXT_PAT to a personal access token." >&2
    return 1
  fi
  url="$(git remote get-url origin 2>/dev/null)" || { echo "No origin remote." >&2; return 1; }
  url="${url%/}"; url="${url%.git}"
  case "$url" in
    *ssh.dev.azure.com:v3/*|*vs-ssh.visualstudio.com:v3/*)
      rest="${url#*:v3/}"                     # org/project/repo
      IFS=/ read -r org PROJECT REPO <<<"$rest" ;;
    https://*dev.azure.com/*)
      rest="${url#*dev.azure.com/}"           # org/project/_git/repo or org/_git/repo
      org="${rest%%/*}"; rest="${rest#*/}" ;;
    https://*.visualstudio.com/*)
      org="${url#https://}"; org="${org##*@}"; org="${org%%.visualstudio.com*}"
      rest="${url#*.visualstudio.com/}"; rest="${rest#DefaultCollection/}" ;;
  esac
  if [[ -z "$REPO" && "$rest" == *_git/* ]]; then
    REPO="${rest##*_git/}"; PROJECT="${rest%%/_git/*}"
    [[ "$rest" == _git/* ]] && PROJECT="$REPO"   # .../_git/<repo> where repo == project
  fi
  [[ -n "$org" && -n "$PROJECT" && -n "$REPO" ]] || { echo "Can't read organization/project/repo from $url." >&2; return 1; }
  ORG_URL="${AZURE_DEVOPS_API_URL:-https://dev.azure.com/$org}"; ORG_URL="${ORG_URL%/}"
  # shellcheck disable=SC2034  # used by _common.sh
  API_BASE="$ORG_URL"
  GIT="$ORG_URL/$PROJECT/_apis/git/repositories/$REPO"
  WEB="https://dev.azure.com/$org/$PROJECT/_git/$REPO"
}

az_pr() { api GET "$GIT/pullrequests/$1?$V"; }
az_threads() { api GET "$GIT/pullRequests/$1/threads?$V" | jq -c '.value // []'; }
strip_ref() { sed 's#^refs/heads/##'; }

p_default_branch() { api GET "$GIT?$V" | jq -r .defaultBranch | strip_ref; }
p_head_sha() { az_pr "$1" | jq -r .lastMergeSourceCommit.commitId; }

p_find_pr() {
  local ref; ref="$(jq -rn --arg b "refs/heads/$1" '$b | @uri')"
  api GET "$GIT/pullrequests?searchCriteria.sourceRefName=$ref&searchCriteria.status=active&$V" \
    | jq -c --arg web "$WEB" '.value[0] // empty | {number: .pullRequestId, url: "\($web)/pullrequest/\(.pullRequestId)"}'
}

p_create_pr() {
  local f
  # Azure DevOps caps a description at 4,000 characters.
  f="$(json --arg t "$1" --arg h "refs/heads/$2" --arg b "refs/heads/$3" --rawfile d "$4" --argjson dr "$5" '
        {title: $t, sourceRefName: $h, targetRefName: $b, isDraft: $dr,
         description: (if ($d | length) > 4000 then $d[0:3950] + "\n\n…(truncated: Azure DevOps limit)" else $d end)}')"
  api POST "$GIT/pullrequests?$V" "$f" \
    | jq -c --arg web "$WEB" '{number: .pullRequestId, url: "\($web)/pullrequest/\(.pullRequestId)"}'
}

p_comments() {
  az_threads "$1" | jq --arg web "$WEB/pullrequest/$1" --arg m "$REVIEW_MARKER" '
    [.[] | select(.threadContext == null and (.isDeleted | not)) | .id as $tid
     | .comments[] | select(.commentType == "text" and (.isDeleted | not) and ((.content // "") | contains($m) | not))
     | {author: .author.displayName, body: .content, created_at: .publishedDate,
        url: "\($web)?discussionId=\($tid)"}]'
}

p_retarget() {
  local f; f="$(json --arg b "refs/heads/$2" '{targetRefName: $b}')"
  api PATCH "$GIT/pullrequests/$1?$V" "$f" | jq -r '"Retargeted !\(.pullRequestId) to \(.targetRefName | sub("^refs/heads/"; ""))"'
}

p_replies_since() {
  az_threads "$1" | jq --arg since "$2" '
    [.[] | select(.threadContext != null and (.isDeleted | not)) | .threadContext as $ctx
     | .comments[] | select(.parentCommentId != 0 and .commentType == "text" and (.isDeleted | not) and .publishedDate > $since)
     | {path: ($ctx.filePath | ltrimstr("/")), line: ($ctx.rightFileStart.line // $ctx.leftFileStart.line), body: .content}]'
}

p_post_inline() {
  local pr="$1" sha="$2" c="$3" md="$4" head f
  head="$(p_head_sha "$pr")" || return 1
  # Threads attach to the latest iteration, so only post inline on that commit.
  [[ "$head" == "$sha" ]] || { echo "the head moved past the reviewed commit" >&2; return 1; }
  f="$(json --argjson c "$c" --arg md "$md" '
    {comments: [{parentCommentId: 0, content: $md, commentType: 1}], status: 1,
     threadContext: {filePath: ("/" + ($c.path | ltrimstr("/"))),
                     rightFileStart: {line: (if ($c.start_line // null) != null and $c.start_line < $c.line
                                             then $c.start_line else $c.line end), offset: 1},
                     rightFileEnd: {line: $c.line, offset: 1}}}')"
  api POST "$GIT/pullRequests/$pr/threads?$V" "$f" >/dev/null
}

# The summary is a closed thread, so it never counts as an open comment.
p_post_summary() {
  local f; f="$(json --arg b "$2" '{comments: [{parentCommentId: 0, content: $b, commentType: 1}], status: 4}')"
  api POST "$GIT/pullRequests/$1/threads?$V" "$f" | jq -r --arg web "$WEB/pullrequest/$1" '"\($web)?discussionId=\(.id)"'
}

p_threads() {
  local pr="$1" threads
  threads="$(az_threads "$pr")" || { echo "Error: couldn't read the pull request's threads." >&2; return 2; }
  jq --arg web "$WEB/pullrequest/$pr" --arg m "$REVIEW_MARKER" '
    [.[] | select((.isDeleted | not) and (.status == "active" or .status == "pending"))
     | ([.comments[] | select(.commentType == "text" and (.isDeleted | not))]) as $cs
     | select(($cs | length) > 0 and (($cs[0].content // "") | contains($m) | not))
     | {thread_id: (.id | tostring), comment_id: $cs[0].id,
        path: (if .threadContext then (.threadContext.filePath | ltrimstr("/")) else null end),
        line: (.threadContext.rightFileStart.line // .threadContext.leftFileStart.line // null),
        outdated: false, author: $cs[0].author.displayName, body: $cs[0].content,
        replies: [$cs[1:][] | {author: .author.displayName, body: .content}],
        url: "\($web)?discussionId=\(.id)", resolved: false}]' <<<"$threads"
}

p_reply() {
  local pr="$1" comment="$2" thread="$3" f
  [[ "$thread" != "-" ]] || { echo "Error: Azure DevOps needs the thread_id from unresolved-threads.sh." >&2; return 1; }
  f="$(json --arg b "$4" --argjson p "$comment" '{parentCommentId: $p, content: $b, commentType: 1}')"
  api POST "$GIT/pullRequests/$pr/threads/$thread/comments?$V" "$f" >/dev/null || return 1
  echo "replied: $WEB/pullrequest/$pr?discussionId=$thread"
}

p_resolve() {
  [[ "$3" != "-" ]] || return 1
  local f; f="$(json '{status: 2}')"   # 2 = fixed
  api PATCH "$GIT/pullRequests/$1/threads/$3?$V" "$f" >/dev/null
}

# Build-validation policies and statuses posted to the pull request.
az_policies() {
  local pr="$1" project_id
  project_id="$(az_pr "$pr" | jq -r .repository.project.id)" || return 1
  api GET "$ORG_URL/$PROJECT/_apis/policy/evaluations?artifactId=vstfs:///CodeReview/CodeReviewId/$project_id/$pr&api-version=7.1-preview.1" \
    | jq -c '.value // []'
}

# Pipeline runs of the reviewed commit, including CI-triggered runs that no branch
# policy or PR status reports. Also whether the repo has any pipeline at all.
az_builds() {
  local sha="$1" pr="$2" repo_id branch builds defs
  repo_id="$(api GET "$GIT?$V" | jq -r .id)" || return 1
  # Only the PR's source branch, so a busy repo can't push the commit's runs off the page.
  branch="$(az_pr "$pr" | jq -r '.sourceRefName | @uri')" || return 1
  builds="$(api GET "$ORG_URL/$PROJECT/_apis/build/builds?repositoryId=$repo_id&repositoryType=TfsGit&branchName=$branch&queryOrder=queueTimeDescending&\$top=200&$V")" || return 1
  defs="$(api GET "$ORG_URL/$PROJECT/_apis/build/definitions?repositoryId=$repo_id&repositoryType=TfsGit&\$top=1&$V")" || return 1
  jq -cn --argjson b "$builds" --argjson d "$defs" --arg sha "$sha" '
    {has_definitions: (($d.value // []) | length > 0),
     checks: ([($b.value // [])[] | select(.sourceVersion == $sha)]
              | group_by(.definition.id) | map(max_by(.id))
              | map({name: "\(.definition.name // "pipeline") #\(.buildNumber // .id)",
                     detail: (if .status == "completed" then .result else .status end),
                     state: (if .status != "completed" then "pending"
                             elif .result == "succeeded" then "success" else "failure" end)}))}'
}

# Statuses posted to the pull request for its latest iteration (or with no iteration).
az_statuses() {
  local pr="$1" last
  last="$(api GET "$GIT/pullRequests/$pr/iterations?$V" | jq -r '[.value[]?.id] | max // 0')" || return 1
  api GET "$GIT/pullRequests/$pr/statuses?$V" \
    | jq -c --argjson last "$last" '[(.value // [])[] | select((.iterationId // $last) == $last)]'
}

p_checks() {
  local sha="$1" pr="$2" statuses policies builds
  statuses="$(az_statuses "$pr")" || return 1
  builds="$(az_builds "$sha" "$pr")" || return 1
  policies="$(az_policies "$pr")" || policies=null
  jq -cn --argjson s "$statuses" --argjson p "$policies" --argjson b "$builds" '
    def st(x): if x == "succeeded" or x == "approved" or x == "notApplicable" then "success"
               elif x == "failed" or x == "error" or x == "rejected" or x == "broken" then "failure"
               else "pending" end;
    ([$s | group_by("\(.context.genre)/\(.context.name)")[] | max_by(.id)
      | {name: ([.context.genre, .context.name] | map(select(. != null and . != "")) | join("/")),
         detail: .state, state: st(.state)}]) as $sc
    | ([($p // [])[] | select(.configuration.type.displayName == "Build")
        | {name: (.configuration.settings.displayName // "Build validation"), detail: .status,
           state: (if .context.isExpired or .context.buildIsNotCurrent then "pending" else st(.status) end)}]) as $pc
    | {checks: ($sc + $pc + $b.checks),
       ci_configured: (if $p == null then null
                       elif ($sc + $pc + $b.checks | length) > 0 or $b.has_definitions then true
                       else false end)}'
}

p_merge_state() {
  local pr="$1" p repo policies ms checks
  for _ in 1 2 3 4 5 6; do
    p="$(az_pr "$pr")" || return 1
    ms="$(jq -r '.mergeStatus // "notSet"' <<<"$p")"
    [[ "$ms" == queued || "$ms" == notSet ]] || break
    sleep 5
  done
  repo="$(api GET "$GIT?$V")" || return 1
  policies="$(az_policies "$pr")" || { echo "Couldn't read the branch policies." >&2; return 1; }
  checks="$(p_checks "$(jq -r .lastMergeSourceCommit.commitId <<<"$p")" "$pr" | jq -c .checks)" \
    || { echo "Couldn't read the checks." >&2; return 1; }
  jq -n --argjson p "$p" --argjson repo "$repo" --argjson pol "$policies" --argjson checks "$checks" '
    ([$pol[] | select(.configuration.isBlocking and ((.status == "approved" or .status == "notApplicable") | not))]) as $open
    | ([$open[] | select(.configuration.type.displayName == "Build")]) as $builds
    | ([$open[] | select(.configuration.type.displayName != "Build")]) as $others
    | {state: (if $p.status == "active" then "open" else $p.status end),
       draft: ($p.isDraft // false),
       base: ($p.targetRefName | sub("^refs/heads/"; "")),
       default_branch: ($repo.defaultBranch | sub("^refs/heads/"; "")),
       head_sha: $p.lastMergeSourceCommit.commitId,
       changes_requested_by: ([$p.reviewers[]? | select(.vote <= -5) | .displayName] | join(", ")),
       methods: ["merge", "squash", "rebase"],
       mergeable: (if $p.mergeStatus == "conflicts" then "dirty"
                   elif $p.mergeStatus != "succeeded" then "blocked"
                   elif ($others | length) > 0 then "blocked"
                   elif ($builds | length) > 0 then "unstable"
                   elif any($checks[]; .state != "success") then "unstable"
                   else "clean" end),
       mergeable_note: (if $p.mergeStatus != "succeeded" and $p.mergeStatus != "conflicts"
                          then "Azure DevOps merge status is \($p.mergeStatus)\(if $p.mergeFailureMessage then ": \($p.mergeFailureMessage)" else "" end)"
                        elif ($others | length) > 0
                          then "branch policy not met: \([$others[] | "\(.configuration.type.displayName) (\(.status))"] | join(", "))"
                        elif ($builds | length) > 0
                          then "build validation is failing or still running: \([$builds[] | .status] | join(", "))"
                        elif any($checks[]; .state != "success")
                          then "checks are failing or still running: \([$checks[] | select(.state != "success") | .name] | join(", "))"
                        else "" end)}'
}

p_merge() {
  local pr="$1" sha="$2" method="$3" strategy f out
  case "$method" in merge) strategy=noFastForward ;; squash) strategy=squash ;; rebase) strategy=rebase ;; esac
  # lastMergeSourceCommit pins the merge: Azure refuses it if the branch moved on.
  f="$(json --arg sha "$sha" --arg s "$strategy" '
    {status: "completed", lastMergeSourceCommit: {commitId: $sha},
     completionOptions: {mergeStrategy: $s, deleteSourceBranch: false, bypassPolicy: false,
                         transitionWorkItems: false}}')"
  out="$(api PATCH "$GIT/pullrequests/$pr?$V" "$f")" || return 1
  for _ in 1 2 3 4 5 6; do
    [[ "$(jq -r .status <<<"$out")" == completed ]] && break
    sleep 5
    out="$(az_pr "$pr")" || return 1
  done
  if [[ "$(jq -r .status <<<"$out")" != completed ]]; then
    echo "Merge status: $(jq -r '.mergeStatus' <<<"$out")$(jq -r 'if .mergeFailureMessage then ": " + .mergeFailureMessage else "" end' <<<"$out")." >&2
    # conflicts, failure and rejectedByPolicy are final: the merge was refused.
    [[ "$(jq -r '.mergeStatus // "notSet"' <<<"$out")" =~ ^(conflicts|failure|rejectedByPolicy)$ ]] && return 1
    return 2
  fi
  jq -r '.lastMergeCommit.commitId[0:7]' <<<"$out"
}

dispatch "$@"
