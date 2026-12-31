#!/usr/bin/env bats
# claim-issue.sh, close-issue.sh and release-issue.sh against a fake gh.

load helpers/common

setup() {
  setup_fake_gh
  # Defaults: an open, unassigned, unlabeled issue with no linked PRs.
  issue '{"state":"open","assignees":[],"labels":[]}'
  fixture GET "$REPO/issues/9/timeline" '[]'
  fixture GET "$REPO/labels/in-progress" '{"name":"in-progress"}'
  fixture POST "$REPO/issues/9/assignees" '{"assignees":[{"login":"claude-bot"}]}'
  echo "Picking this up." >"$BATS_TEST_TMPDIR/claim.md"
}

issue() { fixture GET "$REPO/issues/9" "$1"; }

# --- claim-issue.sh ---------------------------------------------------------------

@test "claim: claims an open, unassigned issue (assign, label, comment)" {
  run "$IW/claim-issue.sh" 9 --comment-file "$BATS_TEST_TMPDIR/claim.md"
  [ "$status" -eq 0 ]
  [[ "$output" == *"claimed: #9"* ]]
  assert_called "POST $REPO/issues/9/assignees assignees[]=claude-bot"
  assert_called "POST $REPO/issues/9/labels labels[]=in-progress"
  assert_called "POST $REPO/issues/9/comments"
  assert_not_called "POST $REPO/labels "
  grep -q "Picking this up." "$GH_LOG.bodies"
}

@test "claim: creates the in-progress label when the repo lacks it" {
  fixture_error GET "$REPO/labels/in-progress"
  run "$IW/claim-issue.sh" 9
  [ "$status" -eq 0 ]
  assert_called "POST $REPO/labels name=in-progress"
}

@test "claim: honors ISSUE_WORKFLOW_LABEL" {
  fixture GET "$REPO/labels/doing" '{"name":"doing"}'
  ISSUE_WORKFLOW_LABEL=doing run "$IW/claim-issue.sh" 9
  [ "$status" -eq 0 ]
  assert_called "POST $REPO/issues/9/labels labels[]=doing"
}

@test "claim: exits 2 with no writes when the issue is assigned to someone else" {
  issue '{"state":"open","assignees":[{"login":"someone-else"}],"labels":[]}'
  run "$IW/claim-issue.sh" 9 --comment-file "$BATS_TEST_TMPDIR/claim.md"
  [ "$status" -eq 2 ]
  [[ "$output" == *"assigned to someone-else"* ]]
  assert_no_writes
}

@test "claim: exits 2 with no writes when the issue is closed" {
  issue '{"state":"closed","assignees":[],"labels":[]}'
  run "$IW/claim-issue.sh" 9
  [ "$status" -eq 2 ]
  assert_no_writes
}

@test "claim: exits 2 with no writes when someone else's in-progress label is on it" {
  issue '{"state":"open","assignees":[],"labels":[{"name":"In-Progress"}]}'
  run "$IW/claim-issue.sh" 9
  [ "$status" -eq 2 ]
  assert_no_writes
}

@test "claim: exits 2 with no writes when an open PR already references the issue" {
  fixture GET "$REPO/issues/9/timeline" '[{"event":"cross-referenced","source":{"issue":{"number":12,"title":"wip","html_url":"u","state":"open","pull_request":{}}}}]'
  run "$IW/claim-issue.sh" 9
  [ "$status" -eq 2 ]
  [[ "$output" == *"#12"* ]]
  assert_no_writes
}

@test "claim: ignores closed PRs in the timeline" {
  fixture GET "$REPO/issues/9/timeline" '[{"event":"cross-referenced","source":{"issue":{"number":12,"title":"old","html_url":"u","state":"closed","pull_request":{}}}}]'
  run "$IW/claim-issue.sh" 9
  [ "$status" -eq 0 ]
}

@test "claim: an issue already assigned to me and labeled needs no new writes" {
  issue '{"state":"open","assignees":[{"login":"claude-bot"}],"labels":[{"name":"in-progress"}]}'
  run "$IW/claim-issue.sh" 9
  [ "$status" -eq 0 ]
  assert_no_writes
}

@test "claim: exits 1 with no writes when the issue can't be read" {
  fixture_error GET "$REPO/issues/9"
  run "$IW/claim-issue.sh" 9
  [ "$status" -eq 1 ]
  assert_no_writes
}

@test "claim: exits 1 with no writes for a missing comment file or unknown argument" {
  run "$IW/claim-issue.sh" 9 --comment-file /nonexistent
  [ "$status" -eq 1 ]
  run "$IW/claim-issue.sh" 9 --bogus
  [ "$status" -eq 1 ]
  assert_no_writes
}

# --- close-issue.sh ---------------------------------------------------------------

merged_pr='{"merged":true,"state":"closed","merge_commit_sha":"abcdef1234567890abcdef1234567890abcdef12","base":{"ref":"main"}}'

@test "close: refuses an unmerged PR with exit 2 and no writes" {
  fixture GET "$REPO/pulls/12" '{"merged":false,"state":"open"}'
  run "$IW/close-issue.sh" 9 12
  [ "$status" -eq 2 ]
  [[ "$output" == *"isn't merged"* ]]
  assert_no_writes
}

@test "close: refuses a PR closed without merging" {
  fixture GET "$REPO/pulls/12" '{"merged":false,"state":"closed"}'
  run "$IW/close-issue.sh" 9 12
  [ "$status" -eq 2 ]
  assert_no_writes
}

@test "close: exits 1 with no writes when the PR can't be read" {
  fixture_error GET "$REPO/pulls/12"
  run "$IW/close-issue.sh" 9 12
  [ "$status" -eq 1 ]
  assert_no_writes
}

@test "close: after a merge, comments with the commit, unlabels and closes the issue" {
  fixture GET "$REPO/pulls/12" "$merged_pr"
  echo "Added tests." >"$BATS_TEST_TMPDIR/summary.md"
  run "$IW/close-issue.sh" 9 12 --summary-file "$BATS_TEST_TMPDIR/summary.md"
  [ "$status" -eq 0 ]
  assert_called "POST $REPO/issues/9/comments"
  assert_called "DELETE $REPO/issues/9/labels/in-progress"
  assert_called "PATCH $REPO/issues/9 state=closed state_reason=completed"
  grep -q 'Resolved by #12 (merged as abcdef1 into `main`).' "$GH_LOG.bodies"
  grep -q "Added tests." "$GH_LOG.bodies"
}

@test "close: doesn't re-close an issue the merge already closed" {
  fixture GET "$REPO/pulls/12" "$merged_pr"
  issue '{"state":"closed","assignees":[],"labels":[]}'
  run "$IW/close-issue.sh" 9 12
  [ "$status" -eq 0 ]
  [[ "$output" == *"already closed"* ]]
  assert_not_called "PATCH"
}

# --- delete-pr-branch.sh and close-issue.sh's branch cleanup -----------------------

merged_branch_pr='{"merged":true,"state":"closed","merge_commit_sha":"abcdef1234567890abcdef1234567890abcdef12","base":{"ref":"main"},"head":{"ref":"fix/9-thing","repo":{"full_name":"acme/widgets"}}}'

# A merged same-repo PR whose branch still exists and that no other open PR uses.
branch_setup() {
  fixture GET "$REPO/pulls/12" "$merged_branch_pr"
  fixture GET "$REPO" '{"default_branch":"main"}'
  fixture GET "$REPO/pulls" '[]'
  fixture GET "$REPO/git/ref/heads/fix/9-thing" '{"ref":"refs/heads/fix/9-thing"}'
}

@test "branch: deletes the merged PR's remote branch" {
  branch_setup
  run "$IW/delete-pr-branch.sh" 12
  [ "$status" -eq 0 ]
  [[ "$output" == *"deleted branch"* ]]
  assert_called "DELETE $REPO/git/refs/heads/fix/9-thing"
}

@test "branch: refuses an unmerged PR with exit 2 and no writes" {
  branch_setup
  fixture GET "$REPO/pulls/12" '{"merged":false,"state":"open","head":{"ref":"fix/9-thing","repo":{"full_name":"acme/widgets"}},"base":{"ref":"main"}}'
  run "$IW/delete-pr-branch.sh" 12
  [ "$status" -eq 2 ]
  assert_no_writes
}

@test "branch: exits 1 with no writes when the PR can't be read" {
  fixture_error GET "$REPO/pulls/12"
  run "$IW/delete-pr-branch.sh" 12
  [ "$status" -eq 1 ]
  assert_no_writes
}

@test "branch: does nothing when the repository already deleted it" {
  branch_setup
  rm "$GH_FIXTURES/$(_key GET "$REPO/git/ref/heads/fix/9-thing").json"   # the ref 404s
  run "$IW/delete-pr-branch.sh" 12
  [ "$status" -eq 0 ]
  [[ "$output" == *"already gone"* ]]
  assert_no_writes
}

@test "branch: keeps the branch when it can't tell whether it still exists" {
  branch_setup
  fixture_error GET "$REPO/git/ref/heads/fix/9-thing"   # not a 404
  run "$IW/delete-pr-branch.sh" 12
  [ "$status" -eq 0 ]
  [[ "$output" == *"couldn't confirm it still exists"* ]]
  assert_no_writes
}

@test "branch: a lookup failure that merely mentions 404 isn't taken for a missing branch" {
  branch_setup
  fixture GET "$REPO/pulls/12" "${merged_branch_pr/fix\/9-thing/fix\/404-page}"
  fixture_error GET "$REPO/git/ref/heads/fix/404-page"   # the fake's error text contains "404" (in the path) but not "HTTP 404"
  run "$IW/delete-pr-branch.sh" 12
  [ "$status" -eq 0 ]
  [[ "$output" == *"couldn't confirm it still exists"* ]]
  assert_no_writes
}

@test "branch: encodes odd characters in the branch name but keeps the slashes" {
  branch_setup
  fixture GET "$REPO/pulls/12" "${merged_branch_pr/fix\/9-thing/fix\/9#a%b}"
  fixture GET "$REPO/git/ref/heads/fix/9%23a%25b" '{"ref":"refs/heads/fix/9#a%b"}'
  run "$IW/delete-pr-branch.sh" 12
  [ "$status" -eq 0 ]
  assert_called "DELETE $REPO/git/refs/heads/fix/9%23a%25b"
}

@test "branch: matches the repository name regardless of case" {
  branch_setup
  fixture GET "$REPO/pulls/12" "${merged_branch_pr/acme\/widgets/Acme\/Widgets}"
  run "$IW/delete-pr-branch.sh" 12
  [ "$status" -eq 0 ]
  [[ "$output" == *"deleted branch"* ]]
}

@test "branch: keeps a branch that lives in a fork" {
  branch_setup
  fixture GET "$REPO/pulls/12" "${merged_branch_pr/acme\/widgets/someone\/widgets}"
  run "$IW/delete-pr-branch.sh" 12
  [ "$status" -eq 0 ]
  [[ "$output" == *"not in acme/widgets"* ]]
  assert_no_writes
}

@test "branch: keeps a PR whose fork was deleted" {
  branch_setup
  fixture GET "$REPO/pulls/12" '{"merged":true,"base":{"ref":"main"},"head":{"ref":"fix/9-thing","repo":null}}'
  run "$IW/delete-pr-branch.sh" 12
  [ "$status" -eq 0 ]
  assert_no_writes
}

@test "branch: never deletes the default branch" {
  branch_setup
  fixture GET "$REPO/pulls/12" '{"merged":true,"base":{"ref":"release"},"head":{"ref":"main","repo":{"full_name":"acme/widgets"}}}'
  run "$IW/delete-pr-branch.sh" 12
  [ "$status" -eq 0 ]
  [[ "$output" == *"default branch"* ]]
  assert_no_writes
}

@test "branch: never deletes the PR's base branch" {
  branch_setup
  fixture GET "$REPO/pulls/12" '{"merged":true,"base":{"ref":"fix/9-thing"},"head":{"ref":"fix/9-thing","repo":{"full_name":"acme/widgets"}}}'
  run "$IW/delete-pr-branch.sh" 12
  [ "$status" -eq 0 ]
  [[ "$output" == *"base branch"* ]]
  assert_no_writes
}

@test "branch: checks open PRs on the branch as head and as base before deleting" {
  branch_setup
  run "$IW/delete-pr-branch.sh" 12
  [ "$status" -eq 0 ]
  assert_called "GET $REPO/pulls?state=open&head=acme:fix%2F9-thing"
  assert_called "GET $REPO/pulls?state=open&base=fix%2F9-thing"
  assert_called "DELETE $REPO/git/refs/heads/fix/9-thing"
}

@test "branch: keeps a branch another open PR uses as its head" {
  branch_setup
  fixture_full GET "$REPO/pulls?state=open&head=acme:fix%2F9-thing&per_page=100" '[{"number":13}]'
  run "$IW/delete-pr-branch.sh" 12
  [ "$status" -eq 0 ]
  [[ "$output" == *"open PR(s) still use it as their head"* ]]
  assert_no_writes
}

@test "branch: keeps a branch another open PR uses as its base" {
  branch_setup
  fixture_full GET "$REPO/pulls?state=open&base=fix%2F9-thing&per_page=100" '[{"number":13}]'
  run "$IW/delete-pr-branch.sh" 12
  [ "$status" -eq 0 ]
  [[ "$output" == *"open PR(s) still use it as their base"* ]]
  assert_no_writes
}

@test "branch: keeps the branch when it can't check for other open PRs" {
  branch_setup
  fixture_error GET "$REPO/pulls"
  run "$IW/delete-pr-branch.sh" 12
  [ "$status" -eq 0 ]
  assert_no_writes
}

@test "branch: keeps the branch when it can't confirm the default branch" {
  branch_setup
  fixture_error GET "$REPO"
  run "$IW/delete-pr-branch.sh" 12
  [ "$status" -eq 0 ]
  assert_no_writes
}

@test "branch: a failed delete warns but still exits 0" {
  branch_setup
  fixture_error DELETE "$REPO/git/refs/heads/fix/9-thing"
  run "$IW/delete-pr-branch.sh" 12
  [ "$status" -eq 0 ]
  [[ "$output" == *"couldn't delete branch"* ]]
  [[ "$output" == *"fake HTTP error"* ]]   # gh's own error text is passed along
}

@test "close: deletes the merged PR's branch after closing the issue" {
  branch_setup
  run "$IW/close-issue.sh" 9 12
  [ "$status" -eq 0 ]
  assert_called "PATCH $REPO/issues/9 state=closed state_reason=completed"
  assert_called "DELETE $REPO/git/refs/heads/fix/9-thing"
}

@test "close: --keep-branch leaves the branch alone" {
  branch_setup
  run "$IW/close-issue.sh" 9 12 --keep-branch
  [ "$status" -eq 0 ]
  assert_called "PATCH $REPO/issues/9"
  assert_not_called "DELETE $REPO/git/refs"
}

@test "close: a branch that can't be deleted doesn't fail the close" {
  branch_setup
  fixture_error DELETE "$REPO/git/refs/heads/fix/9-thing"
  run "$IW/close-issue.sh" 9 12
  [ "$status" -eq 0 ]
  assert_called "PATCH $REPO/issues/9"
}

@test "close: an unmerged PR deletes no branch" {
  branch_setup
  fixture GET "$REPO/pulls/12" '{"merged":false,"state":"open"}'
  run "$IW/close-issue.sh" 9 12
  [ "$status" -eq 2 ]
  assert_not_called "DELETE"
}

# --- release-issue.sh -------------------------------------------------------------

@test "release: removes the label, unassigns me and explains why" {
  run "$IW/release-issue.sh" 9 "Blocked on a design decision."
  [ "$status" -eq 0 ]
  assert_called "DELETE $REPO/issues/9/labels/in-progress"
  assert_called "DELETE $REPO/issues/9/assignees assignees[]=claude-bot"
  assert_called "POST $REPO/issues/9/comments body=Blocked on a design decision."
}

@test "release: refuses without a message and makes no writes" {
  run "$IW/release-issue.sh" 9
  [ "$status" -ne 0 ]
  assert_no_writes
}
