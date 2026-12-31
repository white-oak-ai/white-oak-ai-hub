#!/usr/bin/env bats
# ios-asc-release: check-release-issues.sh, the gate that holds a release.

load helpers/common

setup() {
  setup_fake_gh
  unset GITHUB_REPOSITORY GITHUB_SERVER_URL RELEASE_BLOCKER_LABELS RELEASE_OVERRIDE
  unset GITHUB_ACTOR RELEASE_OVERRIDE_ACTORS
  CHECK="$HUB_ROOT/skills/ios-asc-release/assets/check-release-issues.sh"
}

issue() { printf '{"number":%s,"title":"%s","labels":[{"name":"%s"}]}' "$1" "$2" "$3"; }

@test "release check: no open issues passes" {
  fixture GET "$REPO/issues" '[]'
  run "$CHECK"
  [ "$status" -eq 0 ]
  [[ "$output" == *"No open blocker issues."* ]]
  assert_no_writes
}

@test "release check: bug and user-reported issues block, others are listed" {
  fixture GET "$REPO/issues" "[$(issue 1 'Crash on launch' Bug),$(issue 2 'Login fails' user-reported),$(issue 3 'Dark mode' enhancement)]"
  run "$CHECK"
  [ "$status" -eq 2 ]
  [[ "$output" == *"Open blocker issues (2):"* ]]
  [[ "$output" == *"Other open issues (1)"* ]]
  assert_no_writes
}

@test "release check: pull requests don't count" {
  fixture GET "$REPO/issues" '[{"number":4,"title":"Fix","labels":[{"name":"bug"}],"pull_request":{}}]'
  run "$CHECK"
  [ "$status" -eq 0 ]
}

@test "release check: custom labels replace the defaults" {
  fixture GET "$REPO/issues" "[$(issue 1 'Crash' bug),$(issue 2 'Data loss' sev1)]"
  RELEASE_BLOCKER_LABELS="sev0, sev1" run "$CHECK"
  [ "$status" -eq 2 ]
  [[ "$output" == *"Open blocker issues (1):"* ]]
}

@test "release check: an override reason passes and still lists the blockers" {
  fixture GET "$REPO/issues" "[$(issue 1 'Crash' bug)]"
  RELEASE_OVERRIDE="hotfix for a worse crash" run "$CHECK"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Crash"* ]]
  [[ "$output" == *"Override reason: hotfix for a worse crash"* ]]
}

@test "release check: in CI only a listed login can override" {
  fixture GET "$REPO/issues" "[$(issue 1 'Crash' bug)]"
  export GITHUB_ACTOR=Owner RELEASE_OVERRIDE="hotfix"
  run "$CHECK"
  [ "$status" -eq 2 ]
  [[ "$output" == *"Override refused"* ]]
  RELEASE_OVERRIDE_ACTORS="someone, owner" run "$CHECK"
  [ "$status" -eq 0 ]
}

@test "release check: a Forgejo server that repeats a page fails closed" {
  use_remote https://git.example.test/acme/widgets.git
  cfixture GET "api/v1/$REPO/issues" "[$(issue 7 'Dark mode' enhancement)]"
  run "$CHECK"
  [ "$status" -eq 1 ]
  [[ "$output" == *"repeated a page"* ]]
}

@test "release check: unreadable issues fail closed" {
  fixture_error GET "$REPO/issues"
  RELEASE_OVERRIDE="anything" run "$CHECK"
  [ "$status" -eq 1 ]
}

@test "release check: Forgejo blockers are read with curl" {
  use_remote https://git.example.test/acme/widgets.git
  cfixture GET "api/v1/$REPO/issues" '[]'
  printf '[%s]\n' "$(issue 7 'Crash' bug)" >"$GH_FIXTURES/curl_GET_$(sed 's/[^A-Za-z0-9]/_/g' <<<"api/v1/$REPO/issues?state=open&type=issues&limit=50&page=1").json"
  run "$CHECK"
  [ "$status" -eq 2 ]
  [[ "$output" == *"#7"* ]]
}

@test "release check: a Forgejo error fails closed" {
  use_remote git@git.example.test:acme/widgets.git
  cfixture GET "api/v1/$REPO/issues" '{"message":"no"}' 403
  run "$CHECK"
  [ "$status" -eq 1 ]
}

@test "release check: the scaffold installs it" {
  mkdir "$BATS_TEST_TMPDIR/app"
  "$HUB_ROOT/skills/ios-asc-release/scripts/scaffold-ios-release.sh" --target "$BATS_TEST_TMPDIR/app"
  [ -x "$BATS_TEST_TMPDIR/app/ci/check-release-issues.sh" ]
}

# CI has no `asc`, so this holds the line on spellings the CLI rejects. Check new
# commands against `asc <command> --help`.
@test "no asc commands or flags that the CLI rejects" {
  run grep -rnE 'asc (builds wait-for-processing|testflight (builds|beta-reviews|groups add-build)|versions (set-release-notes|set-phased-release|submit-for-review))|^ *--(json|file)( |$)' "$HUB_ROOT/skills/ios-asc-release"
  [ "$status" -eq 1 ]
}
