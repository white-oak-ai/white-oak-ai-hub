#!/usr/bin/env bats
# merge-pr.sh, wait-for-checks.sh and unresolved-threads.sh against a fake gh.

load helpers/common

SHA=1111111111111111111111111111111111111111
OTHER=2222222222222222222222222222222222222222

setup() {
  setup_fake_gh
  export CHECKS_GRACE=0
  fixture GET "$REPO" '{"default_branch":"main","allow_merge_commit":true,"allow_squash_merge":true,"allow_rebase_merge":true}'
  pr '{}'
  no_threads
  fixture GET "$REPO/pulls/5/reviews" '[{"user":{"login":"reviewer"},"state":"APPROVED","submitted_at":"2026-01-01T00:00:00Z"}]'
  fixture PUT "$REPO/pulls/5/merge" '{"sha":"9999999aaaa","merged":true}'
}

# pr <json overrides>: PR #5, open, clean, targeting main, head at $SHA.
pr() {
  fixture GET "$REPO/pulls/5" "$(jq -c --arg sha "$SHA" '{state:"open",draft:false,mergeable_state:"clean",base:{ref:"main"},head:{sha:$sha}} + .' <<<"$1")"
}

no_threads() {
  fixture POST graphql '{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":false},"nodes":[]}}}}}'
}

checks() { fixture GET "$REPO/commits/$SHA/check-runs" "{\"check_runs\":$1}"; }
statuses() { fixture GET "$REPO/commits/$SHA/status" "{\"statuses\":$1}"; }

# --- merge-pr.sh ------------------------------------------------------------------

@test "merge: merges a clean, approved PR at the approved commit" {
  run "$PW/merge-pr.sh" 5 --sha "$SHA"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Merged PR #5 into main (merge)"* ]]
  assert_called "PUT $REPO/pulls/5/merge merge_method=merge sha=$SHA"
}

@test "merge: falls back to squash when the repo disallows merge commits" {
  fixture GET "$REPO" '{"default_branch":"main","allow_merge_commit":false,"allow_squash_merge":true,"allow_rebase_merge":true}'
  run "$PW/merge-pr.sh" 5 --sha "$SHA"
  [ "$status" -eq 0 ]
  assert_called "PUT $REPO/pulls/5/merge merge_method=squash"
}

@test "merge: --dry-run reports and doesn't merge" {
  run "$PW/merge-pr.sh" 5 --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"Would merge PR #5"* ]]
  assert_no_writes
}

@test "merge: refuses without --sha" {
  run "$PW/merge-pr.sh" 5
  [ "$status" -eq 1 ]
  assert_no_writes
}

@test "merge: refuses a short --sha" {
  run "$PW/merge-pr.sh" 5 --sha 1111111
  [ "$status" -eq 1 ]
  assert_no_writes
}

@test "merge: refuses when the head moved past the approved commit" {
  run "$PW/merge-pr.sh" 5 --sha "$OTHER"
  [ "$status" -eq 1 ]
  [[ "$output" == *"New commits need a review first"* ]]
  assert_no_writes
}

@test "merge: refuses a draft" {
  pr '{"draft":true}'
  run "$PW/merge-pr.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]
  [[ "$output" == *"draft"* ]]
  assert_no_writes
}

@test "merge: refuses a closed PR" {
  pr '{"state":"closed"}'
  run "$PW/merge-pr.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]
  assert_no_writes
}

@test "merge: refuses a PR that targets a non-default branch" {
  pr '{"base":{"ref":"release"}}'
  run "$PW/merge-pr.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]
  [[ "$output" == *"targets 'release'"* ]]
  assert_no_writes
}

@test "merge: refuses with an unresolved review thread" {
  fixture POST graphql '{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":false},"nodes":[
    {"id":"T1","isResolved":false,"isOutdated":false,"path":"a.sh","line":3,
     "comments":{"pageInfo":{"hasNextPage":false},"nodes":[{"databaseId":7,"author":{"login":"reviewer"},"body":"fix","url":"u"}]}}]}}}}}'
  run "$PW/merge-pr.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]
  [[ "$output" == *"1 review thread(s) are still unresolved"* ]]
  assert_no_writes
}

@test "merge: refuses when review threads can't be read in full" {
  fixture_error POST graphql
  fixture_error GET "$REPO/pulls/5/ccr/review_threads"
  run "$PW/merge-pr.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]
  [[ "$output" == *"couldn't read all review threads"* ]]
  assert_no_writes
}

@test "merge: refuses when a reviewer's latest review requests changes" {
  fixture GET "$REPO/pulls/5/reviews" '[
    {"user":{"login":"reviewer"},"state":"APPROVED","submitted_at":"2026-01-01T00:00:00Z"},
    {"user":{"login":"reviewer"},"state":"CHANGES_REQUESTED","submitted_at":"2026-01-02T00:00:00Z"}]'
  run "$PW/merge-pr.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]
  [[ "$output" == *"changes were requested by: reviewer"* ]]
  assert_no_writes
}

@test "merge: a later approval clears an earlier change request" {
  fixture GET "$REPO/pulls/5/reviews" '[
    {"user":{"login":"reviewer"},"state":"CHANGES_REQUESTED","submitted_at":"2026-01-01T00:00:00Z"},
    {"user":{"login":"reviewer"},"state":"APPROVED","submitted_at":"2026-01-02T00:00:00Z"}]'
  run "$PW/merge-pr.sh" 5 --sha "$SHA"
  [ "$status" -eq 0 ]
}

@test "merge: refuses each non-clean merge state" {
  for st in blocked dirty behind unstable draft; do
    pr "{\"mergeable_state\":\"$st\"}"
    run "$PW/merge-pr.sh" 5 --sha "$SHA"
    [ "$status" -eq 1 ] || { echo "state $st: exit $status"; return 1; }
  done
  assert_no_writes
}

@test "merge: unstable with a check still running says to wait, not that it failed" {
  pr '{"mergeable_state":"unstable"}'
  checks '[{"name":"tests","status":"completed","conclusion":"success"},{"name":"review","status":"in_progress","conclusion":null}]'
  statuses '[{"context":"ext-ci","state":"pending"}]'
  run "$PW/merge-pr.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]
  [[ "$output" != *"fail"* ]] || return 1
  [[ "$output" == *"still running: review, ext-ci. Wait with wait-for-checks.sh"* ]] || return 1
  assert_no_writes
}

@test "merge: unstable with a failed check names it" {
  pr '{"mergeable_state":"unstable"}'
  checks '[{"name":"tests","status":"completed","conclusion":"failure"},{"name":"review","status":"in_progress","conclusion":null}]'
  statuses '[{"context":"ext-ci","state":"error"}]'
  run "$PW/merge-pr.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]
  [[ "$output" == *"checks failed: tests: failure, ext-ci: error."* ]] || return 1
  assert_no_writes
}

@test "merge: unstable still refuses when the checks have just passed or can't be read" {
  pr '{"mergeable_state":"unstable"}'
  checks '[{"name":"tests","status":"completed","conclusion":"success"}]'
  statuses '[]'
  run "$PW/merge-pr.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]
  [[ "$output" == *"none is failing or running now"* ]] || return 1
  fixture_error GET "$REPO/commits/$SHA/check-runs"
  run "$PW/merge-pr.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]
  [[ "$output" == *"couldn't be read"* ]] || return 1
  assert_no_writes
}

@test "merge: reports GitHub rejecting the merge" {
  fixture_error PUT "$REPO/pulls/5/merge"
  run "$PW/merge-pr.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]
  [[ "$output" == *"GitHub rejected the merge"* ]]
}

# --- unresolved-threads.sh --------------------------------------------------------

@test "threads: falls back to the ccr REST route when GraphQL is blocked" {
  fixture_error POST graphql
  fixture GET "$REPO/pulls/5/ccr/review_threads" '[{"resolved":false,"outdated":false,"path":"a.sh","line":1,"comment_ids":[7]},{"resolved":true,"outdated":false,"path":"b.sh","line":2,"comment_ids":[8]}]'
  fixture GET "$REPO/pulls/5/comments" '[{"id":7,"user":{"login":"reviewer"},"body":"fix","html_url":"u7"},{"id":8,"user":{"login":"reviewer"},"body":"ok","html_url":"u8"}]'
  run "$PW/unresolved-threads.sh" 5
  [ "$status" -eq 0 ]
  [ "$(jq length <<<"$output")" -eq 1 ]
  [ "$(jq -r '.[0].comment_id' <<<"$output")" = 7 ]
  assert_no_writes
}

@test "threads: --strict exits 3 when only plain REST (no resolution info) is available" {
  fixture_error POST graphql
  fixture_error GET "$REPO/pulls/5/ccr/review_threads"
  run "$PW/unresolved-threads.sh" 5 --strict
  [ "$status" -eq 3 ]
}

# --- wait-for-checks.sh -----------------------------------------------------------

@test "checks: exits 0 when every check passed" {
  checks '[{"name":"lint","status":"completed","conclusion":"success"},{"name":"docs","status":"completed","conclusion":"skipped"}]'
  statuses '[]'
  run "$PW/wait-for-checks.sh" 5 --sha "$SHA"
  [ "$status" -eq 0 ]
  [[ "$output" == *"All 2 check(s) passed"* ]]
  assert_no_writes
}

@test "checks: exits 1 and names a failed check run" {
  checks '[{"name":"lint","status":"completed","conclusion":"success"},{"name":"tests","status":"completed","conclusion":"failure"}]'
  statuses '[]'
  run "$PW/wait-for-checks.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]
  [[ "$output" == *"tests: failure"* ]]
}

@test "checks: exits 1 on a failed commit status" {
  checks '[]'
  statuses '[{"context":"ext-ci","state":"error"}]'
  run "$PW/wait-for-checks.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]
  [[ "$output" == *"ext-ci: error"* ]]
}

@test "checks: exits 2 when checks are still running at the timeout" {
  checks '[{"name":"tests","status":"in_progress","conclusion":null}]'
  statuses '[]'
  run "$PW/wait-for-checks.sh" 5 --sha "$SHA" --timeout 0
  [ "$status" -eq 2 ]
}

@test "checks: a running check without a name is never reported as passed" {
  checks '[{"name":"","status":"in_progress","conclusion":null}]'
  statuses '[]'
  run "$PW/wait-for-checks.sh" 5 --sha "$SHA" --timeout 0
  [ "$status" -eq 2 ]
}

@test "checks: exits 2, never 0, when the checks API can't be read" {
  fixture_error GET "$REPO/commits/$SHA/check-runs"
  statuses '[]'
  run "$PW/wait-for-checks.sh" 5 --sha "$SHA" --timeout 0
  [ "$status" -eq 2 ]
  [[ "$output" == *"couldn't be read"* ]]
}

@test "checks: exits 0 when the repo has no CI at all" {
  checks '[]'
  statuses '[]'
  fixture GET "$REPO/actions/workflows" '{"total_count":0}'
  run "$PW/wait-for-checks.sh" 5 --sha "$SHA"
  [ "$status" -eq 0 ]
  [[ "$output" == *"No CI checks configured"* ]]
}

@test "checks: exits 3 when the PR head isn't the approved commit" {
  run "$PW/wait-for-checks.sh" 5 --sha "$OTHER"
  [ "$status" -eq 3 ]
}

@test "checks: exits 2 for a short --sha or missing arguments" {
  run "$PW/wait-for-checks.sh" 5 --sha 1111111
  [ "$status" -eq 2 ]
  run "$PW/wait-for-checks.sh" 5
  [ "$status" -eq 2 ]
}
