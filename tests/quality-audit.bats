#!/usr/bin/env bats
# quality-audit's scripts: they must run on bash 3.2 as well as current bash.

load helpers/common

setup() {
  setup_fake_gh
  QA="$HUB_ROOT/skills/quality-audit/scripts"
}

@test "detect-stack: collects each list once, including hyphenated list names" {
  mkdir -p e2e .github/workflows
  touch run.sh other.sh e2e/a.sh
  echo "run: shellcheck run.sh" >.github/workflows/ci.yml
  run "$QA/detect-stack.sh" .
  [ "$status" -eq 0 ]
  jq -e '.languages == ["shell"] and .testing.e2e == ["e2e-directory"]
         and .ci.runs == ["lint"] and .testing.unit == []' <<<"$output"
}

@test "create-github-issues: --create files a finding and the summary issue" {
  cat >findings.json <<'JSON'
[{"id":"ci-lint","title":"Lint in CI","category":"ci-cd","priority":"P1","effort":"S",
  "why":"Bugs slip through.","evidence":["ci.yml has no lint step"],"acceptance":["CI runs the linter."]}]
JSON
  fixture GET "$REPO/issues" '[]'
  fixture POST "$REPO/issues" '{"number":7,"html_url":"https://github.com/acme/widgets/issues/7"}'
  run "$QA/create-github-issues.sh" findings.json --create --summary
  [ "$status" -eq 0 ]
  # grep, not [[ ]]: bash 3.2 ignores a failed [[ ]] that isn't a test's last command.
  grep -qF '"id":"ci-lint","status":"created"' <<<"$output"
  grep -qF '"id":"summary","status":"created"' <<<"$output"
}
