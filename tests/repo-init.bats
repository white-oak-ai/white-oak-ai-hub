#!/usr/bin/env bats
# repo-init: audits a repository and adds what is missing without overwriting anything.

load helpers/common

setup() {
  setup_fake_gh
  RI="$HUB_ROOT/skills/repo-init/scripts/repo-init.sh"
  WF=.github/workflows
}

# Everything in the work tree with its content, to compare before and after.
snapshot() { find . -path ./.git -prune -o -type f -exec cksum {} + | sort; }

pr_workflow_file() {  # pr_workflow_file <path> <job id>
  mkdir -p "$(dirname "$1")"
  printf 'name: X\non:\n  pull_request:\njobs:\n  %s:\n    runs-on: ubuntu-latest\n    steps:\n      - run: make\n' "$2" >"$1"
}

fill_in() {  # finish what an agent would: real facts and real CI commands
  printf '# Widgets\n\nFollows https://github.com/white-oak-ai/white-oak-ai-hub/blob/main/docs/SDLC.md\n' >AGENTS.md
  grep -v 'repo-init:todo' "$WF/ci.yml" >ci.tmp
  mv ci.tmp "$WF/ci.yml"
}

@test "repo-init check: an empty repo reports missing items and writes nothing" {
  run "$RI" check
  [ "$status" -eq 1 ]
  [[ "$output" == *"missing  AGENTS.md"* ]]
  [[ "$output" == *"missing  $WF/ci.yml"* ]]
  [ -z "$(snapshot)" ]
}

@test "repo-init apply: creates the files, and a second run changes nothing" {
  run "$RI" apply
  [ "$status" -eq 0 ]
  for f in AGENTS.md CLAUDE.md CHANGELOG.md .gemini/settings.json "$WF/ci.yml" "$WF/secrets.yml" "$WF/ai-review.yml"; do
    [ -f "$f" ]
  done
  before="$(snapshot)"
  run "$RI" apply
  [ "$status" -eq 0 ]
  [ "$before" = "$(snapshot)" ]
  [ ! -s "$GH_LOG" ]
}

@test "repo-init apply: existing files stay as they are and .gitignore is only appended to" {
  mkdir -p .claude/skills/pr-workflow "$WF"
  echo "my rules" >CLAUDE.md
  echo "mine" >.claude/skills/pr-workflow/SKILL.md
  echo "# Changes" >changelog.md
  printf 'dist/' >.gitignore
  run "$RI" apply
  [ "$status" -eq 0 ]
  [ "$(cat CLAUDE.md)" = "my rules" ]
  [ "$(cat .claude/skills/pr-workflow/SKILL.md)" = "mine" ]
  [ "$(cat changelog.md)" = "# Changes" ]
  [ "$(head -n 1 .gitignore)" = "dist/" ]
  grep -qx 'environment.local.yaml' .gitignore
  [[ "$output" == *"edit     CLAUDE.md"* ]]
  [[ "$output" == *"edit     changelog.md"* ]]
}

@test "repo-init apply: a dangling symlink is kept, not written through" {
  ln -s ../outside.md AGENTS.md
  run "$RI" apply
  [ "$status" -eq 0 ]
  [ -L AGENTS.md ]
  [ ! -e ../outside.md ]
}

@test "repo-init apply: a repo with pull request CI gets no second CI workflow" {
  pr_workflow_file "$WF/build.yml" build
  run "$RI" apply
  [ "$status" -eq 0 ]
  [ ! -e "$WF/ci.yml" ]
  [ -f "$WF/secrets.yml" ]
}

@test "repo-init apply: a push-only workflow that mentions pull_request isn't pull request CI" {
  mkdir -p "$WF"
  # shellcheck disable=SC2016  # a GitHub expression
  printf 'on: push # not pull_request\njobs:\n  deploy:\n    if: ${{ !github.event.pull_request }}\n    runs-on: ubuntu-latest\n' >"$WF/deploy.yml"
  run "$RI" apply
  [ "$status" -eq 0 ]
  [ -f "$WF/ci.yml" ]
}

@test "repo-init apply: an existing secret scan is kept" {
  pr_workflow_file "$WF/scan.yml" scan
  echo '      - run: gitleaks git .' >>"$WF/scan.yml"
  run "$RI" apply
  [ "$status" -eq 0 ]
  [ ! -e "$WF/secrets.yml" ]
  [ -f "$WF/ci.yml" ]   # a secret scan on its own isn't the project's CI
}

@test "repo-init apply: one job that builds and scans counts as project CI" {
  pr_workflow_file "$WF/build.yml" build
  echo '      - run: gitleaks git .' >>"$WF/build.yml"
  run "$RI" apply
  [ "$status" -eq 0 ]
  [ ! -e "$WF/ci.yml" ]
  [ ! -e "$WF/secrets.yml" ]
  [[ "$output" == *"edit     pull request CI"*"build.yml"* ]]
}

@test "repo-init apply: a second run changes nothing when skills are symlinked" {
  mkdir -p .agents/skills
  ln -s .agents .claude
  "$RI" apply
  before="$(snapshot)"
  run "$RI" apply
  [ "$status" -eq 0 ]
  [ "$before" = "$(snapshot)" ]
  [[ "$output" == *"ok       .gitignore"* ]]
}

@test "repo-init check: other pull request workflows need confirming until a ruleset requires them" {
  pr_workflow_file "$WF/label.yml" label
  "$RI" apply
  run "$RI" check
  [[ "$output" == *"edit     pull request CI"*"label.yml"* ]]
  "$RI" rulesets --checks secrets
  run "$RI" check
  [[ "$output" == *"edit     pull request CI"* ]]
  "$RI" rulesets --checks label,secrets --force
  run "$RI" check
  [[ "$output" == *"ok       pull request CI"* ]]
}

@test "repo-init apply --add-ci: adds CI next to an unrelated pull request workflow" {
  pr_workflow_file "$WF/label.yml" label
  run "$RI" apply --add-ci
  [ "$status" -eq 0 ]
  [ -f "$WF/ci.yml" ]
}

@test "repo-init rulesets: refuses matrix, reusable and expression-named jobs, accepts the final job" {
  mkdir -p "$WF"
  cat >"$WF/build.yml" <<'YAML'
on: [pull_request]
jobs:
  tests:
    strategy:
      fail-fast: false
      matrix:
        node: [20, 22]
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
  call:
    uses: ./.github/workflows/inner.yml
  named:
    name: Build ${{ github.ref }}
    runs-on: ubuntu-latest
  done:
    needs: [tests, call]
    if: always()
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
YAML
  for job in tests call named; do
    run "$RI" rulesets --checks "$job"
    [ "$status" -eq 2 ]
  done
  [ ! -e .github/rulesets ]
  run "$RI" rulesets --checks done
  [ "$status" -eq 0 ]
}

@test "repo-init: scaffolded CI fails until its placeholders are replaced, and check says so" {
  "$RI" apply
  [ "$(grep -c 'exit 1' "$WF/ci.yml")" -eq 2 ]
  run "$RI" check
  [ "$status" -eq 1 ]
  [[ "$output" == *"edit     $WF/ci.yml"* ]]
}

@test "repo-init apply: workflows use the default branch and the secret scan runs without a config file" {
  "$RI" apply --default-branch develop
  grep -q 'branches: \[develop\]' "$WF/ci.yml"
  grep -q 'branches: \[develop\]' "$WF/secrets.yml"
  grep -q '^  secrets:' "$WF/secrets.yml"
  grep -q 'gitleaks git --log-opts' "$WF/secrets.yml"
  run grep -- '--config' "$WF/secrets.yml"
  [ "$status" -eq 1 ]
}

@test "repo-init apply: AI review finds its reviewer, and check notices when it can't" {
  "$RI" apply
  path="$(sed -n 's/^ *SKILL_PATH: *//p' "$WF/ai-review.yml")"
  [ "$path" = .claude/skills/pr-workflow ]
  [ -f "$path/agents/senior-code-reviewer.md" ]
  [ -x "$path/scripts/post-review.sh" ]
  rm -r "$path/agents"
  run "$RI" check
  [[ "$output" == *"edit     $WF/ai-review.yml"* ]]
}

@test "repo-init apply: installed skills record a version and carry no local config" {
  "$RI" apply --skills pr-workflow
  [ -s .claude/skills/pr-workflow/VERSION ]
  [ -x .claude/skills/pr-workflow/scripts/setup-environment.sh ]
  [ ! -e .claude/skills/issue-workflow ]
  [ -z "$(find .claude -name '*.local.*' -o -name .gitkeep -o -name '.repo-init*')" ]
}

@test "repo-init: keeps local secret files out of git, and example files in it" {
  run "$RI" check
  [[ "$output" == *"missing  .gitignore"*"secret files"* ]] || return 1
  "$RI" apply
  for f in .env .env.local api/.env .dev.vars .dev.vars.staging; do
    git check-ignore -q "$f" || { echo "$f isn't ignored"; return 1; }
  done
  for f in .env.example api/.env.sample .env.template .dev.vars.example; do
    if git check-ignore -q "$f"; then echo "$f is ignored"; return 1; fi
  done
  run "$RI" check
  [[ "$output" == *"ok       .gitignore"*"secret files"* ]]
}

@test "repo-init apply: a repo that already ignores its secret files gets no second rule" {
  printf '%s\n' '.env' '.env*.local' '.dev.vars*' >.gitignore
  "$RI" apply
  [ "$(grep -c 'env' .gitignore)" -eq 4 ]   # the two above, plus the environment.local.yaml rule
  [ "$(grep -c 'dev.vars' .gitignore)" -eq 1 ]
}

@test "repo-init apply: adding the .dev.vars rules keeps a project's own .env exceptions" {
  printf '%s\n' '.env' '.env.*' '!.env.test' >.gitignore
  "$RI" apply
  git check-ignore -q .dev.vars
  run git check-ignore -q .env.test
  [ "$status" -eq 1 ]
}

@test "repo-init check: rules only in .git/info/exclude don't count" {
  printf '%s\n' '.env*' '.dev.vars*' 'environment.local.yaml' >.git/info/exclude
  run "$RI" check
  [[ "$output" == *"missing  .gitignore"*"environment.local.yaml"* ]] || return 1
  [[ "$output" == *"missing  .gitignore"*"secret files"* ]]
}

@test "repo-init check: someone's own global ignore file doesn't count" {
  printf '%s\n' '.env*' '.dev.vars*' 'environment.local.yaml' >"$BATS_TEST_TMPDIR/global"
  git config core.excludesFile "$BATS_TEST_TMPDIR/global"
  run "$RI" check
  [[ "$output" == *"missing  .gitignore"*"environment.local.yaml"* ]] || return 1
  [[ "$output" == *"missing  .gitignore"*"secret files"* ]]
}

@test "repo-init check: asks to confirm env files that are already committed" {
  "$RI" apply
  mkdir api café
  for f in api/.env café/.env .env.production .dev.vars.staging .env.example; do echo x >"$f"; done
  git add -f api/.env café/.env .env.production .dev.vars.staging .env.example
  run "$RI" check
  [[ "$output" == *"ok       committed env files"*"no secrets: "* ]] || return 1
  for f in api/.env café/.env .env.production .dev.vars.staging; do
    [[ "$output" == *"$f"* ]] || { echo "$f isn't listed"; return 1; }
  done
  [[ "$output" != *".env.example"* ]]
}

@test "repo-init apply: an installed skill can write and then check its local config" {
  "$RI" apply
  setup_env=.claude/skills/pr-workflow/scripts/setup-environment.sh
  run "$setup_env" --init --yes
  [ "$status" -eq 0 ]
  grep -q 'default_repo: "acme/widgets"' .claude/skills/pr-workflow/config/environment.local.yaml
  # --check needs PyYAML, which macOS runners don't have.
  python3 -c 'import yaml' 2>/dev/null || skip "PyYAML isn't installed"
  run "$setup_env" --check
  [ "$status" -eq 0 ]
}

@test "repo-init apply: without pr-workflow there is no AI review workflow" {
  run "$RI" apply --skills feature-to-issues
  [ "$status" -eq 0 ]
  [ ! -e "$WF/ai-review.yml" ]
  [[ "$output" == *"needs the pr-workflow skill"* ]]
}

@test "repo-init check: flags files git would ignore" {
  echo '.claude/' >.gitignore
  "$RI" apply
  run "$RI" check
  [ "$status" -eq 1 ]
  [[ "$output" == *"edit     .claude/skills/pr-workflow/SKILL.md"*"ignored by git"* ]]
}

@test "repo-init rulesets: requires the named jobs, and check then passes" {
  "$RI" apply
  fill_in
  run "$RI" rulesets --checks "checks, tests,secrets"
  [ "$status" -eq 0 ]
  [ "$(jq -r '[.rules[] | select(.type == "required_status_checks") | .parameters.required_status_checks[].context] | join(",")' .github/rulesets/main.json)" = "checks,tests,secrets" ]
  run "$RI" check
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "repo-init rulesets: refuses a job that never reports on pull requests" {
  "$RI" apply
  run "$RI" rulesets --checks checks,deploy
  [ "$status" -eq 2 ]
  [[ "$output" == *"'deploy'"* ]]
  [ ! -e .github/rulesets ]
}

@test "repo-init rulesets: uses a job's name over its id, and needs --force to rewrite" {
  pr_workflow_file "$WF/build.yml" build
  sed 's/^    runs-on/    name: "Build app"  # shown in the UI\
    runs-on/' "$WF/build.yml" >w.tmp
  mv w.tmp "$WF/build.yml"
  run "$RI" rulesets --checks build
  [ "$status" -eq 2 ]
  run "$RI" rulesets --checks "Build app"
  [ "$status" -eq 0 ]
  run "$RI" rulesets --checks "Build app"
  [ "$status" -eq 2 ]
  run "$RI" rulesets --checks "Build app" --force
  [ "$status" -eq 0 ]
}

@test "repo-init check: flags a ruleset whose required job has gone" {
  "$RI" apply
  fill_in
  "$RI" rulesets --checks checks,tests
  sed 's/^  tests:/  unit:/' "$WF/ci.yml" >ci.tmp
  mv ci.tmp "$WF/ci.yml"
  run "$RI" check
  [ "$status" -eq 1 ]
  [[ "$output" == *"edit     .github/rulesets/main.json"*"'tests'"* ]]
}

@test "repo-init: runs through a symlinked skill folder" {
  ln -s "$HUB_ROOT/skills/repo-init" "$BATS_TEST_TMPDIR/linked"
  run "$BATS_TEST_TMPDIR/linked/scripts/repo-init.sh" apply
  [ "$status" -eq 0 ]
  [ -f AGENTS.md ]
}

@test "repo-init: a copied skill needs --hub" {
  cp -R "$HUB_ROOT/skills/repo-init" "$BATS_TEST_TMPDIR/copied"
  run "$BATS_TEST_TMPDIR/copied/scripts/repo-init.sh" apply
  [ "$status" -eq 2 ]
  [[ "$output" == *"--hub"* ]]
  [ -z "$(snapshot)" ]
  run "$BATS_TEST_TMPDIR/copied/scripts/repo-init.sh" apply --hub "$HUB_ROOT"
  [ "$status" -eq 0 ]
}

@test "repo-init: refuses bad input before writing anything" {
  run "$RI"
  [ "$status" -eq 2 ]
  run "$RI" apply --skills pr-workflow,nope
  [ "$status" -eq 2 ]
  run "$RI" apply --default-branch 'x]; y'
  [ "$status" -eq 2 ]
  run "$RI" apply --repo "$HUB_ROOT"
  [ "$status" -eq 2 ]
  run "$RI" apply --repo "$BATS_TEST_TMPDIR"
  [ "$status" -eq 2 ]
  [ -z "$(snapshot)" ]
}
