#!/usr/bin/env bash
# Delete the remote head branch of a merged PR, once the work is done.
#
# Usage: delete-pr-branch.sh <pr>
#
# Deletes the branch only when that is safe, and says why when it doesn't:
#   - the PR is merged (exit 2 if not: an open PR's branch is the only copy of that work);
#   - the head branch lives in this repository, not a fork;
#   - it is neither the default branch nor the PR's base branch;
#   - no other open PR uses it as head or base (deleting it would close a stacked PR);
#   - it still exists (a repository that deletes head branches on merge already removed it).
# A skip or a failed delete (for example a protected branch) is reported and exits 0: the
# issue is already closed, so cleanup must never fail the run. Exit 1 only when the PR
# can't be read.
#
# Local branches are not touched here; pr-workflow removes them after the merge.
set -uo pipefail
source "$(dirname "$0")/_lib.sh"

pr="${1:?Usage: delete-pr-branch.sh <pr>}"

owner_repo="$(repo_slug)" || exit 1
owner="${owner_repo%%/*}"

pr_json="$(gh api "repos/$owner_repo/pulls/$pr")" || { echo "Error: couldn't read PR #$pr." >&2; exit 1; }
if [[ "$(jq -r .merged <<<"$pr_json")" != "true" ]]; then
  echo "Not deleting a branch: PR #$pr isn't merged (state: $(jq -r .state <<<"$pr_json"))." >&2
  exit 2
fi

head_ref="$(jq -r '.head.ref // ""' <<<"$pr_json")"
head_repo="$(jq -r '.head.repo.full_name // ""' <<<"$pr_json")"
base_ref="$(jq -r '.base.ref // ""' <<<"$pr_json")"

skip() { echo "kept branch ${head_ref:+\`$head_ref\`}: $1"; exit 0; }

[[ -n "$head_ref" ]] || skip "PR #$pr doesn't record a head branch."
# GitHub names ignore case. Deny unless the match succeeds, so that an error here keeps the
# branch. (macOS bash 3.2 has no ${var,,}.)
same_repo=no
shopt -s nocasematch
[[ "$head_repo" == "$owner_repo" ]] && same_repo=yes
shopt -u nocasematch
[[ "$same_repo" == yes ]] \
  || skip "it lives in ${head_repo:-a deleted fork}, not in $owner_repo."
[[ "$head_ref" != "$base_ref" ]] || skip "it is the PR's base branch."

default_branch="$(gh api "repos/$owner_repo" --jq .default_branch 2>/dev/null)" \
  || skip "couldn't confirm it isn't the default branch."
[[ "$head_ref" != "$default_branch" ]] || skip "it is the default branch."

# Another open PR on this branch would be closed (as head) or retargeted (as base) by the delete.
for side in head base; do
  open="$(gh api "repos/$owner_repo/pulls?state=open&$side=$([[ $side == head ]] && echo "$owner:")$(uri_encode "$head_ref")&per_page=100" \
    --jq length 2>/dev/null)" || skip "couldn't check for open PRs using it as their $side."
  [[ "${open:-0}" == "0" ]] || skip "$open open PR(s) still use it as their $side."
done

# Encode each path segment (git allows "#" and "%" in branch names) but keep the "/".
ref_path="$(jq -rn --arg s "$head_ref" '$s | split("/") | map(@uri) | join("/")')"

if ! err="$(gh api "repos/$owner_repo/git/ref/heads/$ref_path" 2>&1 >/dev/null)"; then
  [[ "$err" == *"HTTP 404"* ]] || skip "couldn't confirm it still exists (${err:-no error text})."
  echo "branch already gone: \`$head_ref\`"
  exit 0
fi

if err="$(gh api -X DELETE "repos/$owner_repo/git/refs/heads/$ref_path" 2>&1 >/dev/null)"; then
  echo "deleted branch: \`$head_ref\`"
else
  echo "Warning: couldn't delete branch \`$head_ref\` (${err:-no error text}). Left in place." >&2
fi
exit 0
