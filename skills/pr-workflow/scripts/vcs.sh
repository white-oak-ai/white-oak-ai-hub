#!/usr/bin/env bash
# Pull request (merge request) basics that work the same on every supported git host:
# GitHub, GitLab, Bitbucket Cloud and Azure DevOps. The host comes from the origin
# remote; see vcs_provider in _lib.sh.
#
# Usage:
#   vcs.sh provider                      -> github | gitlab | bitbucket | azure
#   vcs.sh default-branch                -> e.g. main
#   vcs.sh find-pr <branch>              -> {"number":N,"url":"..."} for the open PR from
#                                           that branch, or nothing
#   vcs.sh create-pr --title T --head <branch> --base <branch> --body-file F [--draft]
#                                        -> {"number":N,"url":"..."}
#   vcs.sh head-sha <pr>                 -> full commit SHA at the PR's head
#   vcs.sh comments <pr>                 -> the conversation (not code threads), as
#                                           [{author, body, created_at, url}]
#   vcs.sh retarget <pr> <base>          -> point the PR at another base branch
#   vcs.sh replies-since <pr> <ISO time> -> replies on code threads after that time,
#                                           as [{path, line, body}]
#
# On GitHub everything is REST (gh api), never GraphQL, which Claude Code cloud
# sessions block.
set -uo pipefail
source "$(dirname "$0")/_lib.sh"
route_provider "$@"   # GitLab, Bitbucket, Azure DevOps: providers/<host>.sh

sub="${1:-}"; shift || true
[[ "$sub" == provider ]] && { echo github; exit 0; }
repo="$(repo_slug)" || exit 1

case "$sub" in
  default-branch)
    gh api "repos/$repo" --jq .default_branch ;;
  find-pr)
    branch="${1:?find-pr needs a branch}"
    gh api "repos/$repo/pulls?head=${repo%%/*}:$branch&state=open" \
      | jq -c '.[0] // empty | {number, url: .html_url}' ;;
  create-pr)
    title="" head="" base="" body="" draft=false
    while (( $# )); do
      case "$1" in
        --title) title="$2"; shift ;; --head) head="$2"; shift ;;
        --base) base="$2"; shift ;; --body-file) body="$2"; shift ;;
        --draft) draft=true ;;
        *) echo "create-pr: unknown option $1" >&2; exit 1 ;;
      esac
      shift
    done
    [[ -n "$title" && -n "$head" && -n "$base" && -f "$body" ]] \
      || { echo "Usage: vcs.sh create-pr --title T --head BRANCH --base BRANCH --body-file FILE [--draft]" >&2; exit 1; }
    args=(-f title="$title" -f head="$head" -f base="$base" -F body=@"$body")
    $draft && args+=(-F draft=true)
    gh api "repos/$repo/pulls" "${args[@]}" | jq -c '{number, url: .html_url}' ;;
  head-sha)
    pr_head_sha "${1:?head-sha needs a PR number}" ;;
  comments)
    gh api --paginate "repos/$repo/issues/${1:?comments needs a PR number}/comments" \
      | jq -s 'add // [] | [.[] | {author: .user.login, body, created_at, url: .html_url}]' ;;
  retarget)
    gh api -X PATCH "repos/$repo/pulls/${1:?retarget needs a PR number}" -f base="${2:?retarget needs a base branch}" \
      --jq '"Retargeted #\(.number) to \(.base.ref)"' ;;
  replies-since)
    gh api --paginate "repos/$repo/pulls/${1:?replies-since needs a PR number}/comments" \
      | jq -s --arg since "${2:?replies-since needs a time}" \
          'add // [] | [.[] | select(.in_reply_to_id != null and .created_at > $since) | {path, line, body}]' ;;
  *)
    echo "Usage: vcs.sh provider | default-branch | find-pr <branch> | create-pr ... | head-sha <pr> | comments <pr> | retarget <pr> <base> | replies-since <pr> <time>" >&2
    exit 1 ;;
esac
