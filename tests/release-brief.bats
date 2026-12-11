#!/usr/bin/env bats
# release-brief's collect.sh and count-tests.sh. Both are read-only, so every test also
# checks that nothing was written to GitHub.

load helpers/common

RB="$HUB_ROOT/skills/release-brief/scripts"

setup() {
  setup_fake_gh
  OUT="$BATS_TEST_TMPDIR/out"
  fixture GET "$REPO" '{"full_name":"acme/widgets","default_branch":"dev","created_at":"2026-10-11T00:00:00Z","pushed_at":"2026-12-10T00:00:00Z","description":"x"}'
  fixture GET "$REPO/branches" '[{"name":"dev"},{"name":"main"}]'
  fixture GET "$REPO/tags" '[{"name":"v1.0","commit":{"sha":"abc"}}]'
  fixture GET "$REPO/releases" '[]'
  fixture GET "$REPO/milestones" '[{"number":1,"title":"1.0","state":"closed","description":"Prove the idea","due_on":null,"created_at":"2026-10-11T00:00:00Z","closed_at":"2026-11-02T00:00:00Z","open_issues":0,"closed_issues":3}]'
  fixture GET "$REPO/pulls" '[
    {"number":5,"title":"Add tests","base":{"ref":"dev"},"head":{"ref":"feat/5"},"merged_at":"2026-10-20T00:00:00Z","labels":[{"name":"test"}],"milestone":{"title":"1.0"},"body":"b"},
    {"number":6,"title":"Abandoned","base":{"ref":"dev"},"head":{"ref":"feat/6"},"merged_at":null,"labels":[],"milestone":null,"body":null}]'
  fixture GET "$REPO/issues" '[
    {"number":4,"title":"Crash on launch","state":"closed","state_reason":"completed","labels":[{"name":"bug"}],"milestone":null,"created_at":"2026-10-19T00:00:00Z","closed_at":"2026-10-20T00:00:00Z","body":"b"},
    {"number":5,"title":"Add tests","state":"closed","pull_request":{"url":"x"},"labels":[],"milestone":null,"created_at":"2026-10-19T00:00:00Z","closed_at":"2026-10-20T00:00:00Z","body":"b"}]'
}

@test "collect: writes every file, keeps merged PRs and real issues only" {
  run "$RB/collect.sh" --out "$OUT"
  [ "$status" -eq 0 ]
  for f in repo branches tags releases milestones pulls issues; do [ -f "$OUT/$f.json" ]; done
  [ "$(jq -r .default_branch "$OUT/repo.json")" = "dev" ]
  [ "$(jq -c '[.[].number]' "$OUT/pulls.json")" = "[5]" ]
  [ "$(jq -r '.[0].base' "$OUT/pulls.json")" = "dev" ]
  [ "$(jq -c '[.[].number]' "$OUT/issues.json")" = "[4]" ]
  [ "$(jq -r '.[0].description' "$OUT/milestones.json")" = "Prove the idea" ]
  [[ "$output" == *"pulls: 1"* ]]
  [[ "$output" == *"issues: 1"* ]]
  assert_called "GET $REPO/milestones?state=all&per_page=100&page=1"
  assert_no_writes
}

@test "collect: --repo overrides the origin remote" {
  fixture GET "repos/other/app" '{"full_name":"other/app","default_branch":"main"}'
  for p in branches tags releases milestones pulls issues; do fixture GET "repos/other/app/$p" '[]'; done
  run "$RB/collect.sh" --repo other/app --out "$OUT"
  [ "$status" -eq 0 ]
  assert_called "GET repos/other/app/pulls?"
  assert_not_called "GET $REPO/pulls"
  assert_no_writes
}

@test "collect: pages until a short page, and stops at --max-pages" {
  # The fake gh answers every page the same, so a full page of 100 keeps it paging.
  fixture GET "$REPO/tags" "$(jq -nc '[range(100) | {name: "v\(.)", commit: {sha: "s"}}]')"
  run "$RB/collect.sh" --out "$OUT" --max-pages 3
  [ "$status" -eq 0 ]
  [[ "$output" == *"stopped repos/acme/widgets/tags at 3 pages"* ]]
  [ "$(grep -c "^GET $REPO/tags" "$GH_LOG")" -eq 3 ]
  [ "$(jq length "$OUT/tags.json")" -eq 300 ]
  assert_no_writes
}

@test "collect: exits 2 when the repo can't be read" {
  fixture_error GET "$REPO"
  run "$RB/collect.sh" --out "$OUT"
  [ "$status" -eq 2 ]
  [[ "$output" == *"couldn't read acme/widgets"* ]]
  assert_no_writes
}

@test "collect: exits 1 without --out" {
  run "$RB/collect.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Usage"* ]]
  assert_no_writes
}

@test "count-tests: counts unit and UI test functions by language" {
  mkdir -p App/Tests AppUITests web py
  printf 'final class A: XCTestCase {\n  func testOne() {}\n  @MainActor func testTwo() async {}\n  func helper() {}\n}\n@Test func swiftTesting() {}\n' >App/Tests/ATests.swift
  printf 'class B: XCTestCase {\n  func testLaunch() {}\n}\n' >AppUITests/BTests.swift
  printf "describe('x', () => {\n  it('a', () => {})\n  test('b', () => {})\n})\n" >web/a.test.ts
  printf 'def test_a():\n    pass\ndef helper():\n    pass\n' >py/test_x.py
  git add -A && git -c user.email=t@t -c user.name=t commit -qm tests
  run "$RB/count-tests.sh"
  [ "$status" -eq 0 ]
  [ "$(jq .unit <<<"$output")" -eq 6 ]
  [ "$(jq .ui <<<"$output")" -eq 1 ]
  [ "$(jq .by_language.swift.unit <<<"$output")" -eq 3 ]
  [ "$(jq .by_language.swift.ui <<<"$output")" -eq 1 ]
  [ "$(jq .by_language.js.unit <<<"$output")" -eq 2 ]
  [ "$(jq .by_language.python.unit <<<"$output")" -eq 1 ]
}

@test "count-tests: exits 1 for a ref that doesn't exist" {
  run "$RB/count-tests.sh" no-such-ref
  [ "$status" -eq 1 ]
  [[ "$output" == *"isn't a commit"* ]]
}
