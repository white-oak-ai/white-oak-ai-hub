#!/usr/bin/env bats
# pr-workflow on GitLab, Bitbucket Cloud and Azure DevOps, against a fake curl.
# The GitHub paths are covered by pr-workflow.bats and must behave exactly as before.

load helpers/common

SHA=1111111111111111111111111111111111111111
OTHER=2222222222222222222222222222222222222222

setup() {
  setup_fake_gh
  export CHECKS_GRACE=0
  unset PR_WORKFLOW_PROVIDER GITLAB_TOKEN GL_TOKEN BITBUCKET_TOKEN BITBUCKET_EMAIL \
        BITBUCKET_API_TOKEN AZURE_DEVOPS_EXT_PAT AZURE_DEVOPS_PAT AZURE_DEVOPS_TOKEN SYSTEM_ACCESSTOKEN
}

# --- Detecting the host ---------------------------------------------------------------

@test "detect: GitHub, GitHub Enterprise and git proxies stay on GitHub" {
  for url in https://github.com/acme/widgets.git git@github.com:acme/widgets.git \
             https://github.example.com/acme/widgets http://127.0.0.1:41234/git/acme/widgets; do
    use_remote "$url"
    run "$PW/vcs.sh" provider
    [ "$output" = github ] || { echo "$url -> $output"; return 1; }
  done
}

@test "detect: GitLab, Bitbucket and Azure DevOps from the remote URL" {
  check() { use_remote "$1"; run "$PW/vcs.sh" provider; [ "$output" = "$2" ] || { echo "$1 -> $output"; return 1; }; }
  check https://gitlab.com/acme/sub/widgets.git gitlab
  check git@gitlab.example.com:acme/widgets.git gitlab
  check ssh://git@gitlab.example.com:2222/acme/widgets.git gitlab
  check https://user@bitbucket.org/acme/widgets.git bitbucket
  check git@bitbucket.org:acme/widgets.git bitbucket
  check https://acme@dev.azure.com/acme/Widgets/_git/widgets azure
  check git@ssh.dev.azure.com:v3/acme/Widgets/widgets azure
  check https://acme.visualstudio.com/DefaultCollection/Widgets/_git/widgets azure
}

@test "detect: PR_WORKFLOW_PROVIDER and git config override the host" {
  use_remote https://code.example.com/acme/widgets.git
  run "$PW/vcs.sh" provider; [ "$output" = github ]
  git config pr-workflow.provider gitlab
  run "$PW/vcs.sh" provider; [ "$output" = gitlab ]
  PR_WORKFLOW_PROVIDER=azure-devops run "$PW/vcs.sh" provider; [ "$output" = azure ]
  PR_WORKFLOW_PROVIDER=svn run "$PW/vcs.sh" provider; [ "$status" -eq 1 ]
}

@test "detect: Bitbucket Server is refused, not treated as GitHub" {
  use_remote https://bitbucket.example.com/scm/acme/widgets.git
  run "$PW/merge-pr.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Bitbucket Server/Data Center"* ]]
  assert_no_writes
}

@test "copilot: unavailable off GitHub, so the chain falls back" {
  use_remote https://gitlab.com/acme/widgets.git
  export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/cfg"
  "$PW/reviewer-config.sh" set copilot >/dev/null
  run "$PW/reviewer-chain.sh"
  [[ "$(head -1 <<<"$output")" == copilot*unavailable*GitHub-only* ]]
  run "$PW/request-copilot-review.sh" 5
  [ "$status" -eq 1 ]
  [[ "$output" == *"only runs on GitHub"* ]]
}

@test "copilot: still offered on GitHub" {
  export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/cfg"
  "$PW/reviewer-config.sh" set copilot >/dev/null
  run "$PW/reviewer-chain.sh"
  [[ "$(head -1 <<<"$output")" == copilot$'\t'ready* ]]
}

@test "providers: say how to sign in when no token is set" {
  use_remote https://gitlab.com/acme/widgets.git
  run "$PW/unresolved-threads.sh" 5
  [ "$status" -eq 1 ]; [[ "$output" == *GITLAB_TOKEN* ]]
  use_remote git@bitbucket.org:acme/widgets.git
  run "$PW/merge-pr.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]; [[ "$output" == *"not signed in to Bitbucket"* ]]
  use_remote https://dev.azure.com/acme/Widgets/_git/widgets
  run "$PW/wait-for-checks.sh" 5 --sha "$SHA"
  [ "$status" -eq 2 ]; [[ "$output" == *AZURE_DEVOPS_EXT_PAT* ]]
}

# --- GitLab -----------------------------------------------------------------------------

GL=api/v4/projects/acme%2Fsub%2Fwidgets
MR=$GL/merge_requests

gitlab() {
  use_remote https://gitlab.com/acme/sub/widgets.git
  export GITLAB_TOKEN=test-token
  cfixture GET "$GL" '{"default_branch":"main","squash_option":"default_off"}'
  gl_mr '{}'
  cfixture GET "$MR/5/discussions" '[]'
  cfixture GET "$MR/5/reviewers" '[{"user":{"username":"rev"},"state":"approved"}]'
  cfixture GET "$GL/repository/commits/$SHA/statuses" '[{"name":"tests","status":"success","allow_failure":false}]'
}

# gl_mr <json overrides>: MR !5, open and mergeable at $SHA.
gl_mr() {
  cfixture GET "$MR/5" "$(jq -c --arg sha "$SHA" '{iid:5,state:"opened",draft:false,target_branch:"main",
    sha:$sha,detailed_merge_status:"mergeable",web_url:"https://gitlab.com/acme/sub/widgets/-/merge_requests/5"} + .' <<<"$1")"
}

@test "gitlab: vcs finds, opens (as draft) and reads merge requests" {
  gitlab
  cfixture GET "$MR" '[{"iid":5,"web_url":"https://gitlab.com/x/-/merge_requests/5"}]'
  run "$PW/vcs.sh" find-pr feat/x
  [ "$output" = '{"number":5,"url":"https://gitlab.com/x/-/merge_requests/5"}' ]
  grep -q "^GET $MR?state=opened&source_branch=feat%2Fx" "$GH_LOG"
  run "$PW/vcs.sh" default-branch; [ "$output" = main ]
  run "$PW/vcs.sh" head-sha 5; [ "$output" = "$SHA" ]
  echo "body" >"$BATS_TEST_TMPDIR/body.md"
  cfixture POST "$MR" '{"iid":6,"web_url":"u6"}'
  run "$PW/vcs.sh" create-pr --title "Add x" --head feat/x --base main --body-file "$BATS_TEST_TMPDIR/body.md" --draft
  [ "$output" = '{"number":6,"url":"u6"}' ]
  sent_bodies | grep -q '"title":"Draft: Add x","source_branch":"feat/x","target_branch":"main","description":"body\\n"'
}

@test "gitlab: lists only unresolved resolvable threads" {
  gitlab
  cfixture GET "$MR/5/discussions" '[
    {"id":"d1","individual_note":false,"notes":[
      {"id":11,"resolvable":true,"resolved":false,"author":{"username":"rev"},"body":"fix it","system":false,
       "position":{"new_path":"a.sh","new_line":3,"head_sha":"'"$SHA"'"}},
      {"id":12,"resolvable":true,"resolved":false,"author":{"username":"me"},"body":"why?","system":false}]},
    {"id":"d2","individual_note":false,"notes":[{"id":21,"resolvable":true,"resolved":true,"author":{"username":"rev"},"body":"ok","system":false}]},
    {"id":"d3","individual_note":true,"notes":[{"id":31,"resolvable":false,"resolved":false,"author":{"username":"bot"},"body":"note","system":false}]}]'
  run "$PW/unresolved-threads.sh" 5
  [ "$status" -eq 0 ]
  [ "$(jq length <<<"$output")" -eq 1 ]
  [ "$(jq -r '.[0] | "\(.thread_id) \(.comment_id) \(.path):\(.line) \(.outdated) \(.replies | length)"' <<<"$output")" = "d1 11 a.sh:3 false 1" ]
  assert_no_writes
}

@test "gitlab: replies on the discussion and resolves it" {
  gitlab
  cfixture POST "$MR/5/discussions/d1/notes" '{"id":99}'
  run "$PW/reply-thread.sh" 5 11 d1 "Fixed in abc1234: done" --resolve
  [ "$status" -eq 0 ]
  [[ "$output" == *"replied: https://gitlab.com/acme/sub/widgets/-/merge_requests/5#note_99"* ]]
  [[ "$output" == *"resolved: true"* ]]
  assert_called "PUT $MR/5/discussions/d1?resolved=true"
}

@test "gitlab: posts inline threads on the reviewed version, and a summary note" {
  gitlab
  cfixture GET "$MR/5/versions" '[{"head_commit_sha":"'"$SHA"'","base_commit_sha":"b","start_commit_sha":"s"}]'
  cfixture POST "$MR/5/notes" '{"id":7}'
  printf '%s' '{"verdict":"request_changes","summary":"Two issues.","comments":[
    {"path":"a.sh","line":3,"severity":"major","title":"Bug","body":"Off by one."}]}' >"$BATS_TEST_TMPDIR/f.json"
  run "$PW/post-review.sh" 5 "$BATS_TEST_TMPDIR/f.json" 1 --reviewer "Claude Opus" --sha "$SHA"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Posted review with 1 inline comment(s)"* ]]
  sent_bodies | head -1 | jq -e '.position | .head_sha == "'"$SHA"'" and .base_sha == "b" and .start_sha == "s" and .new_path == "a.sh" and .new_line == 3'
  sent_bodies | tail -1 | jq -e '.body | contains("Senior review — round 1") and contains("Claude Opus") and contains("pr-workflow:senior-review")'
}

@test "gitlab: an inline comment GitLab rejects goes into the summary" {
  gitlab
  cfixture GET "$MR/5/versions" '[{"head_commit_sha":"'"$SHA"'","base_commit_sha":"b","start_commit_sha":"s"}]'
  cfixture POST "$MR/5/discussions" '{"message":"line_code invalid"}' 400
  cfixture POST "$MR/5/notes" '{"id":7}'
  printf '%s' '{"verdict":"approve","summary":"Fine.","comments":[{"path":"a.sh","line":30,"severity":"nit","title":"Name","body":"Rename."}]}' >"$BATS_TEST_TMPDIR/f.json"
  run "$PW/post-review.sh" 5 "$BATS_TEST_TMPDIR/f.json" 2 --sha "$SHA"
  [ "$status" -eq 0 ]
  [[ "$output" == *"0 inline comment(s), 1 in the summary"* ]]
  sent_bodies | tail -1 | jq -e '.body | contains("`a.sh:30`")'
}

@test "gitlab: checks pass, ignore allowed failures, and fail on a real failure" {
  gitlab
  cfixture GET "$GL/repository/commits/$SHA/statuses" '[{"name":"lint","status":"success","allow_failure":false},
    {"name":"flaky","status":"failed","allow_failure":true}]'
  run "$PW/wait-for-checks.sh" 5 --sha "$SHA"
  [ "$status" -eq 0 ]; [[ "$output" == *"All 2 check(s) passed"* ]]
  cfixture GET "$GL/repository/commits/$SHA/statuses" '[{"name":"tests","status":"failed","allow_failure":false}]'
  run "$PW/wait-for-checks.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]; [[ "$output" == *"tests: failed"* ]]
  cfixture GET "$GL/repository/commits/$SHA/statuses" '[{"name":"tests","status":"running","allow_failure":false}]'
  run "$PW/wait-for-checks.sh" 5 --sha "$SHA" --timeout 0
  [ "$status" -eq 2 ]
  run "$PW/wait-for-checks.sh" 5 --sha "$OTHER"
  [ "$status" -eq 3 ]
}

@test "gitlab: no pipelines at all means no CI" {
  gitlab
  cfixture GET "$GL/repository/commits/$SHA/statuses" '[]'
  cfixture GET "$GL/pipelines" '[]'
  run "$PW/wait-for-checks.sh" 5 --sha "$SHA"
  [ "$status" -eq 0 ]; [[ "$output" == *"No CI checks configured"* ]]
}

@test "gitlab: merges only the reviewed commit" {
  gitlab
  cfixture PUT "$MR/5/merge" '{"state":"merged","merge_commit_sha":"9999999aaaa"}'
  run "$PW/merge-pr.sh" 5 --sha "$SHA"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Merged #5 into main (merge): 9999999"* ]]
  sent_bodies | tail -1 | jq -e '.sha == "'"$SHA"'" and .squash == false'
}

@test "gitlab: refuses when the head moved, a thread is open, changes were requested or GitLab blocks it" {
  gitlab
  run "$PW/merge-pr.sh" 5 --sha "$OTHER"
  [ "$status" -eq 1 ]; [[ "$output" == *"New commits need a review first"* ]]

  cfixture GET "$MR/5/discussions" '[{"id":"d1","notes":[{"id":1,"resolvable":true,"resolved":false,"author":{"username":"h"},"body":"no","system":false}]}]'
  run "$PW/merge-pr.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]; [[ "$output" == *"1 review thread(s) are still unresolved"* ]]
  cfixture GET "$MR/5/discussions" '[]'

  cfixture GET "$MR/5/reviewers" '[{"user":{"username":"rev"},"state":"requested_changes"}]'
  run "$PW/merge-pr.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]; [[ "$output" == *"changes were requested by: rev"* ]]
  cfixture GET "$MR/5/reviewers" '[]'

  for ds in not_approved ci_must_pass conflict need_rebase merge_request_blocked; do
    gl_mr "{\"detailed_merge_status\":\"$ds\"}"
    run "$PW/merge-pr.sh" 5 --sha "$SHA"
    [ "$status" -eq 1 ] || { echo "$ds: exit $status"; return 1; }
  done
  gl_mr '{"draft":true}'
  run "$PW/merge-pr.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]; [[ "$output" == *draft* ]]
  gl_mr '{"target_branch":"release"}'
  run "$PW/merge-pr.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]; [[ "$output" == *"targets 'release'"* ]]
  assert_not_called "PUT $MR/5/merge"
}

@test "gitlab: reports GitLab refusing the merge (head moved at the last moment)" {
  gitlab
  cfixture PUT "$MR/5/merge" '{"message":"SHA does not match HEAD of source branch"}' 409
  run "$PW/merge-pr.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]
  [[ "$output" == *"GitLab rejected the merge"*"409"* ]]
}

# --- Bitbucket Cloud ------------------------------------------------------------------

BB=2.0/repositories/acme/widgets
SHORT=111111111111

bitbucket() {
  use_remote git@bitbucket.org:acme/widgets.git
  export BITBUCKET_TOKEN=test-token
  cfixture GET "$BB" '{"mainbranch":{"name":"main"}}'
  cfixture GET "$BB/commit/$SHORT" '{"hash":"'"$SHA"'"}'
  bb_pr '{}'
  cfixture GET "$BB/pullrequests/5/comments" '{"values":[]}'
  cfixture GET "$BB/pullrequests/5/diffstat" '{"values":[{"status":"modified"}]}'
  cfixture GET "$BB/commit/$SHA/statuses" '{"values":[{"name":"build","state":"SUCCESSFUL"}]}'
}

bb_pr() {
  cfixture GET "$BB/pullrequests/5" "$(jq -c --arg h "$SHORT" '{id:5,state:"OPEN",draft:false,title:"T",
    source:{commit:{hash:$h}},destination:{branch:{name:"main",merge_strategies:["merge_commit","squash"]}},
    participants:[],links:{html:{href:"https://bitbucket.org/acme/widgets/pull-requests/5"}}} + .' <<<"$1")"
}

@test "bitbucket: expands the short head hash to the full commit" {
  bitbucket
  run "$PW/vcs.sh" head-sha 5
  [ "$output" = "$SHA" ]
}

@test "bitbucket: lists unresolved inline threads with their replies" {
  bitbucket
  cfixture GET "$BB/pullrequests/5/comments" '{"values":[
    {"id":1,"inline":{"path":"a.sh","to":3},"content":{"raw":"fix"},"user":{"display_name":"Rev"},"deleted":false,"links":{"html":{"href":"u1"}}},
    {"id":2,"parent":{"id":1},"inline":{"path":"a.sh","to":3},"content":{"raw":"why"},"user":{"display_name":"Me"},"deleted":false,"links":{"html":{"href":"u2"}}},
    {"id":3,"inline":{"path":"b.sh","to":1},"resolution":{"type":"resolved"},"content":{"raw":"ok"},"user":{"display_name":"Rev"},"deleted":false,"links":{"html":{"href":"u3"}}},
    {"id":4,"content":{"raw":"LGTM"},"user":{"display_name":"Human"},"deleted":false,"links":{"html":{"href":"u4"}}}]}'
  run "$PW/unresolved-threads.sh" 5
  [ "$status" -eq 0 ]
  [ "$(jq length <<<"$output")" -eq 1 ]
  [ "$(jq -r '.[0] | "\(.comment_id) \(.path):\(.line) \(.replies[0].body)"' <<<"$output")" = "1 a.sh:3 why" ]
  run "$PW/vcs.sh" comments 5
  [ "$(jq -r '.[0].body' <<<"$output")" = LGTM ]
}

@test "bitbucket: replies under the comment and resolves the thread" {
  bitbucket
  cfixture POST "$BB/pullrequests/5/comments" '{"id":9,"links":{"html":{"href":"u9"}}}'
  run "$PW/reply-thread.sh" 5 1 - "Fixed in abc1234" --resolve
  [ "$status" -eq 0 ]
  [[ "$output" == *"replied: u9"* && "$output" == *"resolved: true"* ]]
  sent_bodies | head -1 | jq -e '.parent.id == 1'
  assert_called "POST $BB/pullrequests/5/comments/1/resolve"
}

@test "bitbucket: posts inline comments with the line range, then a summary" {
  bitbucket
  cfixture POST "$BB/pullrequests/5/comments" '{"id":9,"links":{"html":{"href":"u9"}}}'
  printf '%s' '{"verdict":"approve","summary":"Good.","comments":[{"path":"a.sh","line":5,"start_line":3,"severity":"minor","title":"T","body":"B"}]}' >"$BATS_TEST_TMPDIR/f.json"
  run "$PW/post-review.sh" 5 "$BATS_TEST_TMPDIR/f.json" 1 --sha "$SHA"
  [ "$status" -eq 0 ]
  sent_bodies | head -1 | jq -e '.inline == {"path":"a.sh","to":5,"start_to":3}'
}

@test "bitbucket: checks map build statuses" {
  bitbucket
  run "$PW/wait-for-checks.sh" 5 --sha "$SHA"
  [ "$status" -eq 0 ]
  cfixture GET "$BB/commit/$SHA/statuses" '{"values":[{"name":"build","state":"FAILED"}]}'
  run "$PW/wait-for-checks.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]; [[ "$output" == *"build: FAILED"* ]]
  cfixture GET "$BB/commit/$SHA/statuses" '{"values":[]}'
  cfixture GET "$BB/pipelines_config" '{"enabled":false}'
  run "$PW/wait-for-checks.sh" 5 --sha "$SHA"
  [ "$status" -eq 0 ]; [[ "$output" == *"No CI checks configured"* ]]
}

@test "bitbucket: refuses to merge without --allow-unpinned, since it can't pin the commit" {
  bitbucket
  run "$PW/merge-pr.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]
  [[ "$output" == *"can't pin a merge to the reviewed commit"* ]]
  assert_not_called "POST $BB/pullrequests/5/merge"
}

@test "bitbucket: merges with --allow-unpinned when everything else passes" {
  bitbucket
  cfixture POST "$BB/pullrequests/5/merge" '{"state":"MERGED","merge_commit":{"hash":"9999999aaaa"}}'
  run "$PW/merge-pr.sh" 5 --sha "$SHA" --allow-unpinned
  [ "$status" -eq 0 ]
  [[ "$output" == *"Merged #5 into main (merge): 9999999"* ]]
  sent_bodies | tail -1 | jq -e '.merge_strategy == "merge_commit" and .close_source_branch == false'
}

@test "bitbucket: still refuses failing builds, conflicts and change requests" {
  bitbucket
  cfixture GET "$BB/commit/$SHA/statuses" '{"values":[{"name":"build","state":"INPROGRESS"}]}'
  run "$PW/merge-pr.sh" 5 --sha "$SHA" --allow-unpinned
  [ "$status" -eq 1 ]; [[ "$output" == *"failing or still running"* ]]
  cfixture GET "$BB/commit/$SHA/statuses" '{"values":[]}'
  cfixture GET "$BB/pullrequests/5/diffstat" '{"values":[{"status":"merge conflict"}]}'
  run "$PW/merge-pr.sh" 5 --sha "$SHA" --allow-unpinned
  [ "$status" -eq 1 ]; [[ "$output" == *"merge conflicts"* ]]
  cfixture GET "$BB/pullrequests/5/diffstat" '{"values":[]}'
  bb_pr '{"participants":[{"state":"changes_requested","user":{"display_name":"Rev"}}]}'
  run "$PW/merge-pr.sh" 5 --sha "$SHA" --allow-unpinned
  [ "$status" -eq 1 ]; [[ "$output" == *"changes were requested by: Rev"* ]]
  assert_not_called "POST $BB/pullrequests/5/merge"
}

# --- Azure DevOps ------------------------------------------------------------------------

AZ="acme/Widgets%20App/_apis/git/repositories/widgets"

azure() {
  use_remote "https://acme@dev.azure.com/acme/Widgets%20App/_git/widgets"
  export AZURE_DEVOPS_EXT_PAT=test-pat
  cfixture GET "$AZ" '{"id":"r1","defaultBranch":"refs/heads/main"}'
  az_pr '{}'
  cfixture GET "$AZ/pullRequests/5/iterations" '{"value":[{"id":1},{"id":2}]}'
  az_builds '[]'
  cfixture GET "acme/Widgets%20App/_apis/build/definitions" '{"value":[]}'
  cfixture GET "$AZ/pullRequests/5/threads" '{"value":[]}'
  cfixture GET "$AZ/pullRequests/5/statuses" '{"value":[]}'
  az_policies '[]'
}

az_pr() {
  cfixture GET "$AZ/pullrequests/5" "$(jq -c --arg sha "$SHA" '{pullRequestId:5,status:"active",isDraft:false,
    targetRefName:"refs/heads/main",mergeStatus:"succeeded",lastMergeSourceCommit:{commitId:$sha},
    repository:{project:{id:"p1"}},reviewers:[]} + .' <<<"$1")"
}

az_builds() { cfixture GET "acme/Widgets%20App/_apis/build/builds" "{\"value\":$1}"; }
az_policies() { cfixture GET "acme/Widgets%20App/_apis/policy/evaluations" "{\"value\":$1}"; }

@test "azure: reads org, project and repo from every remote form" {
  export AZURE_DEVOPS_EXT_PAT=test-pat
  for url in "https://acme@dev.azure.com/acme/Widgets%20App/_git/widgets" \
             "git@ssh.dev.azure.com:v3/acme/Widgets%20App/widgets" \
             "https://acme.visualstudio.com/DefaultCollection/Widgets%20App/_git/widgets"; do
    use_remote "$url"
    cfixture GET "$AZ" '{"defaultBranch":"refs/heads/main"}'
    run "$PW/vcs.sh" default-branch
    [ "$output" = main ] || { echo "$url -> $output"; return 1; }
  done
}

@test "azure: lists open threads, skipping closed, system and review-summary threads" {
  azure
  cfixture GET "$AZ/pullRequests/5/threads" '{"value":[
    {"id":10,"status":"active","isDeleted":false,"threadContext":{"filePath":"/a.sh","rightFileStart":{"line":3}},
     "comments":[{"id":1,"commentType":"text","content":"fix","author":{"displayName":"Rev"}},
                 {"id":2,"commentType":"text","content":"why","author":{"displayName":"Me"}}]},
    {"id":11,"status":"fixed","isDeleted":false,"comments":[{"id":1,"commentType":"text","content":"done","author":{"displayName":"Rev"}}]},
    {"id":12,"status":"active","isDeleted":false,"comments":[{"id":1,"commentType":"system","content":"voted","author":{"displayName":"Sys"}}]},
    {"id":13,"status":"active","isDeleted":false,"comments":[{"id":1,"commentType":"text","content":"x <!-- pr-workflow:senior-review -->","author":{"displayName":"Me"}}]}]}'
  run "$PW/unresolved-threads.sh" 5
  [ "$status" -eq 0 ]
  [ "$(jq length <<<"$output")" -eq 1 ]
  [ "$(jq -r '.[0] | "\(.thread_id) \(.comment_id) \(.path):\(.line) \(.replies | length)"' <<<"$output")" = "10 1 a.sh:3 1" ]
}

@test "azure: replies in the thread and marks it fixed; needs the thread id" {
  azure
  run "$PW/reply-thread.sh" 5 1 10 "Fixed in abc1234" --resolve
  [ "$status" -eq 0 ]
  assert_called "POST $AZ/pullRequests/5/threads/10/comments?api-version=7.1"
  assert_called "PATCH $AZ/pullRequests/5/threads/10?api-version=7.1"
  sent_bodies | tail -1 | jq -e '.status == 2'
  run "$PW/reply-thread.sh" 5 1 - "x"
  [ "$status" -eq 1 ]
}

@test "azure: posts file threads and a closed summary thread" {
  azure
  cfixture POST "$AZ/pullRequests/5/threads" '{"id":20}'
  printf '%s' '{"verdict":"approve","summary":"Good.","comments":[{"path":"a.sh","line":4,"severity":"nit","title":"T","body":"B"}]}' >"$BATS_TEST_TMPDIR/f.json"
  run "$PW/post-review.sh" 5 "$BATS_TEST_TMPDIR/f.json" 1 --sha "$SHA"
  [ "$status" -eq 0 ]
  sent_bodies | head -1 | jq -e '.threadContext.filePath == "/a.sh" and .threadContext.rightFileStart.line == 4 and .status == 1'
  sent_bodies | tail -1 | jq -e '.status == 4 and (.threadContext == null)'
}

@test "azure: checks use PR statuses and build-validation policies" {
  azure
  cfixture GET "$AZ/pullRequests/5/statuses" '{"value":[{"id":1,"state":"succeeded","context":{"genre":"ci","name":"lint"}}]}'
  az_policies '[{"status":"approved","configuration":{"isBlocking":true,"type":{"displayName":"Build"},"settings":{"displayName":"PR build"}},"context":{}}]'
  run "$PW/wait-for-checks.sh" 5 --sha "$SHA"
  [ "$status" -eq 0 ]; [[ "$output" == *"All 2 check(s) passed"* ]]
  az_policies '[{"status":"rejected","configuration":{"isBlocking":true,"type":{"displayName":"Build"},"settings":{"displayName":"PR build"}},"context":{}}]'
  run "$PW/wait-for-checks.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]; [[ "$output" == *"PR build: rejected"* ]]
  cfixture GET "$AZ/pullRequests/5/statuses" '{"value":[]}'
  az_policies '[]'
  run "$PW/wait-for-checks.sh" 5 --sha "$SHA"
  [ "$status" -eq 0 ]; [[ "$output" == *"No CI checks configured"* ]]
}

@test "azure: completes the PR pinned to the reviewed commit, never bypassing policy" {
  azure
  cfixture PATCH "$AZ/pullrequests/5" '{"status":"completed","lastMergeCommit":{"commitId":"9999999aaaa"}}'
  run "$PW/merge-pr.sh" 5 --sha "$SHA" --method squash
  [ "$status" -eq 0 ]
  [[ "$output" == *"Merged #5 into main (squash): 9999999"* ]]
  sent_bodies | tail -1 | jq -e '.lastMergeSourceCommit.commitId == "'"$SHA"'" and .completionOptions.bypassPolicy == false and .completionOptions.mergeStrategy == "squash"'
}

@test "azure: refuses unmet policies, rejecting reviewers and conflicts" {
  azure
  az_policies '[{"status":"running","configuration":{"isBlocking":true,"type":{"displayName":"Minimum number of reviewers"}}}]'
  run "$PW/merge-pr.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]; [[ "$output" == *"branch policy not met: Minimum number of reviewers"* ]]
  az_policies '[]'
  az_pr '{"reviewers":[{"displayName":"Rev","vote":-10}]}'
  run "$PW/merge-pr.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]; [[ "$output" == *"changes were requested by: Rev"* ]]
  az_pr '{"mergeStatus":"conflicts"}'
  run "$PW/merge-pr.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]; [[ "$output" == *"merge conflicts"* ]]
  assert_not_called "PATCH $AZ/pullrequests/5"
}

@test "gitlab: merged-results pipelines are read from the MR's pipeline jobs" {
  gitlab
  cfixture GET "$GL/repository/commits/$SHA/statuses" '[]'
  gl_mr '{"head_pipeline":{"id":77,"sha":"3333333333333333333333333333333333333333"}}'
  cfixture GET "$GL/repository/commits/3333333333333333333333333333333333333333" '{"parent_ids":["aaaa","'"$SHA"'"]}'
  cfixture GET "$GL/pipelines/77/jobs" '[{"name":"tests","status":"failed","allow_failure":false}]'
  cfixture GET "$GL/pipelines/77/bridges" '[]'
  run "$PW/wait-for-checks.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]; [[ "$output" == *"tests: failed"* ]]
  run "$PW/merge-pr.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]; [[ "$output" == *"failing or still running"* ]]
  assert_not_called "PUT $MR/5/merge"
}

@test "gitlab: a failed commit lookup can't read as 'no checks'" {
  gitlab
  cfixture GET "$GL/repository/commits/$SHA/statuses" '[]'
  gl_mr '{"head_pipeline":{"id":77,"sha":"3333333333333333333333333333333333333333"}}'
  cfixture GET "$GL/pipelines" '[{"id":1}]'
  run "$PW/wait-for-checks.sh" 5 --sha "$SHA" --timeout 0
  [ "$status" -eq 2 ]; [[ "$output" == *"couldn't be read"* ]]
}

@test "gitlab: a failing merged-results pipeline counts even when the branch pipeline passed" {
  gitlab
  gl_mr '{"head_pipeline":{"id":77,"sha":"3333333333333333333333333333333333333333"}}'
  cfixture GET "$GL/repository/commits/3333333333333333333333333333333333333333" '{"parent_ids":["aaaa","'"$SHA"'"]}'
  cfixture GET "$GL/pipelines/77/jobs" '[{"name":"unit","status":"success","allow_failure":false}]'
  cfixture GET "$GL/pipelines/77/bridges" '[{"name":"downstream","status":"failed","allow_failure":false}]'
  run "$PW/wait-for-checks.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]; [[ "$output" == *"downstream: failed"* ]]
}

@test "gitlab: a pipeline that isn't for the reviewed commit doesn't count" {
  gitlab
  cfixture GET "$GL/repository/commits/$SHA/statuses" '[]'
  gl_mr '{"head_pipeline":{"id":77,"sha":"3333333333333333333333333333333333333333"}}'
  cfixture GET "$GL/repository/commits/3333333333333333333333333333333333333333" '{"parent_ids":["aaaa","bbbb"]}'
  cfixture GET "$GL/pipelines" '[{"id":1}]'
  run "$PW/wait-for-checks.sh" 5 --sha "$SHA"
  [ "$status" -eq 0 ]; [[ "$output" == *"No checks ran for this commit"* ]]
  assert_not_called "GET $GL/pipelines/77/jobs"
}

@test "gitlab: an http remote still talks to the API over https" {
  use_remote http://gitlab.example.com/acme/widgets.git
  export GITLAB_TOKEN=t
  run "$PW/vcs.sh" default-branch
  grep -q "^GET https://gitlab.example.com/api/v4/projects/acme%2Fwidgets" "$GH_LOG.urls"
  ! grep -q "http://" "$GH_LOG.urls"
}

@test "gitlab: an MR that GitLab accepted but hasn't merged is reported as not confirmed" {
  gitlab
  cfixture PUT "$MR/5/merge" '{"state":"opened"}'
  run "$PW/merge-pr.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Not confirmed: GitLab accepted the merge"* ]]
  [[ "$output" != *"rejected"* ]]
}

@test "bitbucket: a reply whose parent isn't listed doesn't hang" {
  bitbucket
  cfixture GET "$BB/pullrequests/5/comments" '{"values":[
    {"id":2,"parent":{"id":1},"inline":{"path":"a.sh","to":3},"content":{"raw":"orphan"},"user":{"display_name":"Me"},"deleted":false,"links":{"html":{"href":"u2"}}}]}'
  # A time limit without `timeout`, which macOS doesn't ship: the alarm survives exec.
  run perl -e 'alarm shift; exec @ARGV' 10 "$PW/unresolved-threads.sh" 5
  [ "$status" -eq 0 ]
}

@test "bitbucket: a merge still running in the background is reported as not confirmed" {
  bitbucket
  cfixture POST "$BB/pullrequests/5/merge" '{"type":"task"}'
  cfixture GET "$BB/pullrequests/5/diffstat" '{"values":[]}'
  run "$PW/merge-pr.sh" 5 --sha "$SHA" --allow-unpinned
  [ "$status" -eq 1 ]; [[ "$output" == *"Not confirmed: Bitbucket accepted the merge"* ]]
}

@test "azure: a failing CI pipeline run with no branch policy still blocks" {
  azure
  az_builds '[{"id":9,"sourceVersion":"'"$SHA"'","status":"completed","result":"failed","definition":{"id":1,"name":"CI"},"buildNumber":"42"}]'
  run "$PW/wait-for-checks.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]; [[ "$output" == *"CI #42: failed"* ]]
  run "$PW/merge-pr.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]; [[ "$output" == *"checks are failing or still running: CI #42"* ]]
  assert_not_called "PATCH $AZ/pullrequests/5"
}

@test "azure: pipelines defined but none ran for the commit is not 'no CI'" {
  azure
  cfixture GET "acme/Widgets%20App/_apis/build/definitions" '{"value":[{"id":1}]}'
  run "$PW/wait-for-checks.sh" 5 --sha "$SHA"
  [ "$status" -eq 0 ]; [[ "$output" == *"No checks ran for this commit"* ]]
}

@test "azure: statuses from an earlier iteration don't count" {
  azure
  cfixture GET "$AZ/pullRequests/5/statuses" '{"value":[{"id":1,"iterationId":1,"state":"succeeded","context":{"genre":"ci","name":"ext"}},
    {"id":2,"iterationId":2,"state":"pending","context":{"genre":"ci","name":"ext"}}]}'
  run "$PW/wait-for-checks.sh" 5 --sha "$SHA" --timeout 0
  [ "$status" -eq 2 ]
}

@test "azure: unreadable pipeline runs mean checks can't be read, not 'no CI'" {
  azure
  cfixture GET "acme/Widgets%20App/_apis/build/builds" '{"message":"no Build scope"}' 401
  run "$PW/wait-for-checks.sh" 5 --sha "$SHA" --timeout 0
  [ "$status" -eq 2 ]; [[ "$output" == *"couldn't be read"* ]]
}

@test "bitbucket: a merge that finishes in the background is confirmed by re-reading the PR" {
  bitbucket
  cfixture POST "$BB/pullrequests/5/merge" '{"type":"task"}'
  printf '%s\n' '{"id":5,"state":"MERGED","merge_commit":{"hash":"9999999aaaa"}}' >"$GH_FIXTURES/curl_GET_2_0_repositories_acme_widgets_pullrequests_5.after.json"
  run "$PW/merge-pr.sh" 5 --sha "$SHA" --allow-unpinned
  [ "$status" -eq 0 ]; [[ "$output" == *"Merged #5 into main (merge): 9999999"* ]]
}

@test "azure: a completion Azure refused is a refusal, not 'not confirmed'" {
  azure
  cfixture PATCH "$AZ/pullrequests/5" '{"status":"active","mergeStatus":"rejectedByPolicy","mergeFailureMessage":"policy"}'
  printf '%s\n' '{"status":"active","mergeStatus":"rejectedByPolicy","mergeFailureMessage":"policy"}' \
    >"$GH_FIXTURES/curl_GET_acme_Widgets_20App__apis_git_repositories_widgets_pullrequests_5.after.json"
  run "$PW/merge-pr.sh" 5 --sha "$SHA"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Azure DevOps rejected the merge"*"rejectedByPolicy"* ]]
}
