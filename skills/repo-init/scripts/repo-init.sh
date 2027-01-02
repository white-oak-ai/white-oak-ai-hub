#!/usr/bin/env bash
# Set up a repository for agentic development, following the starter checklist in
# docs/SDLC.md. Works on new and existing repositories.
#
# Usage:
#   repo-init.sh check    [options]   Report what is ok, missing or needs edits. Writes nothing.
#   repo-init.sh apply    [options]   Create what is missing, then report.
#   repo-init.sh rulesets --checks <a,b> [--force] [options]
#                                     Write the rulesets a human imports, requiring those CI jobs.
#
# Options:
#   --repo <dir>             Repository to set up (default: current directory)
#   --hub <dir>              Checkout of white-oak-ai-hub (default: the one this script is in)
#   --skills <a,b>           Hub skills to install (default: feature-to-issues,issue-workflow,pr-workflow)
#   --add-ci                 apply: add ci.yml even though other pull request workflows exist
#   --default-branch <name>  Default: what origin/HEAD points at, else main
#
# apply never changes a file that exists, except .gitignore, which it only appends to.
# Nothing here commits, pushes or calls GitHub.
#
# Exit codes: check: 0 all ok, 1 something is missing or needs edits.
#             apply, rulesets: 0 done. Any command: 2 usage or environment error.
set -euo pipefail

TODO_MARK="repo-init:todo"
SKILLS="feature-to-issues,issue-workflow,pr-workflow"
REPO="."
HUB=""
CHECKS=""
BRANCH=""
FORCE=false
ADD_CI=false

die() { echo "Error: $*" >&2; exit 2; }
usage() { sed -n '2,/^set -euo/p' "$0" | sed -e '$d' -e 's/^# \{0,1\}//'; }

cmd="${1:-}"
case "$cmd" in
  check|apply|rulesets) shift ;;
  -h|--help|help) usage; exit 0 ;;
  *) usage >&2; exit 2 ;;
esac
while (( $# )); do
  case "$1" in
    --force) FORCE=true; shift; continue ;;
    --add-ci) ADD_CI=true; shift; continue ;;
    --repo|--hub|--skills|--checks|--default-branch) (( $# > 1 )) || die "$1 needs a value" ;;
    *) die "unknown option: $1" ;;
  esac
  case "$1" in
    --repo) REPO="$2" ;;
    --hub) HUB="$2" ;;
    --skills) SKILLS="$2" ;;
    --checks) CHECKS="$2" ;;
    --default-branch) BRANCH="$2" ;;
  esac
  shift 2
done

# --- locate the hub and the target -----------------------------------------------------

here="$(cd -P "$(dirname "$0")" && pwd)"   # -P: follow a symlinked skill back to the hub
skill_dir="$(dirname "$here")"
is_hub() { [[ -f "$1/templates/agents-template/AGENTS.md" && -f "$1/skills/pr-workflow/SKILL.md" ]]; }

if [[ -z "$HUB" ]]; then HUB="$(dirname "$(dirname "$skill_dir")")"; fi
is_hub "$HUB" || die "no hub checkout at $HUB. Clone it and pass its path:
  git clone https://github.com/white-oak-ai/white-oak-ai-hub.git <dir>   then   --hub <dir>"
HUB="$(cd -P "$HUB" && pwd)"

REPO="$(git -C "$REPO" rev-parse --show-toplevel 2>/dev/null)" || die "--repo must be inside a git repository"
cd "$REPO"
if is_hub "$REPO"; then die "$REPO is the hub itself; run this on another repository"; fi

if [[ -z "$BRANCH" ]]; then
  BRANCH="$(git symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null || true)"
  BRANCH="${BRANCH#origin/}"
  BRANCH="${BRANCH:-main}"
fi
[[ "$BRANCH" =~ ^[A-Za-z0-9._/-]+$ ]] || die "unsupported default branch name: $BRANCH"

# split <a,b>: one trimmed, non-empty entry per line.
split() { tr ',' '\n' <<<"$1" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e '/^$/d'; }
SKILL_LIST="$(split "$SKILLS")"
for s in $SKILL_LIST; do
  [[ "$s" =~ ^[a-z0-9-]+$ && -f "$HUB/skills/$s/SKILL.md" ]] || die "the hub has no skill named '$s'"
done

# --- reading workflows -----------------------------------------------------------------

workflows() { find .github/workflows -maxdepth 1 \( -name '*.yml' -o -name '*.yaml' \) 2>/dev/null | sort; }

# on_pull_request <file>: true if the workflow's own `on:` block has pull_request.
on_pull_request() {
  awk '
    { sub(/(^|[[:space:]])#.*/, "") }
    /^["\047]?on["\047]?:/ { inside = 1; print; next }
    /^[^[:space:]]/ { inside = 0 }
    inside { print }
  ' "$1" | grep -Eq '(^|[^A-Za-z_])pull_request([^A-Za-z_]|$)'
}

# job_names <file> [all]: the check name each job reports: its `name:`, or its id without
# one. Leaves out jobs that never report under a fixed name: a matrix reports "tests (20)",
# a reusable workflow "call / inner", and a name can hold an expression. `all` keeps them.
job_names() {
  awk -v all="${2:-}" '
    function indent(s) { match(s, /^ */); return RLENGTH }
    function flush() {
      if (label == "") label = job
      if (job != "" && (all != "" || (!varies && index(label, "${{") == 0))) print label
      job = ""; label = ""; varies = 0; key = ""
    }
    /^[[:space:]]*(#|$)/ { next }
    /^jobs:/ { inside = 1; next }
    /^[^[:space:]]/ { flush(); inside = 0 }
    !inside { next }
    {
      i = indent($0)
      if (!outer) outer = i
      if (i == outer) { flush(); job = $0; gsub(/^ +|["\047]|:.*$/, "", job); inner = 0; next }
      if (!inner) inner = i
      if (i == inner) { key = $0; gsub(/^ +|:.*$/, "", key) }
      if (i == inner && key == "uses") varies = 1
      if (key == "strategy" && $0 ~ /matrix/) varies = 1
      if (i == inner && key == "name") {
        label = $0; sub(/^ +name:[[:space:]]*/, "", label); sub(/[[:space:]]+#.*$/, "", label)
        gsub(/^["\047]|["\047]$/, "", label)
      }
    }
    END { flush() }
  ' "$1"
}

# Every check name that can report on a pull request.
pr_checks() {
  local f
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    if on_pull_request "$f"; then job_names "$f"; fi
  done <<<"$(workflows)"
}

scans_secrets() { grep -Eiq 'gitleaks|trufflehog' "$1"; }

# project_ci: pull request workflows that could build and test the project, so not the AI
# review or one whose only job is named as a secret scan (a build job can also scan). It can't tell a build from, say, a labeler.
project_ci() {
  local f jobs
  while IFS= read -r f; do
    case "$f" in ''|*/ai-review.y*ml) continue ;; esac
    on_pull_request "$f" || continue
    if scans_secrets "$f"; then
      jobs="$(job_names "$f" all)"
      if (( $(wc -l <<<"$jobs") < 2 )) && grep -Eiq 'gitleaks|trufflehog|secret|scan' <<<"$(basename "$f") $jobs"; then continue; fi
    fi
    echo "$f"
  done <<<"$(workflows)"
}

has_secret_scan() {
  local f
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    if on_pull_request "$f" && scans_secrets "$f"; then return 0; fi
  done <<<"$(workflows)"
  return 1
}

# --- check -----------------------------------------------------------------------------

open_items=0
report() {  # report <ok|missing|edit> <item> <detail>
  printf '%-8s %-32s %s\n' "$1" "$2" "$3"
  [[ "$1" == ok ]] || open_items=$((open_items + 1))
}

# usable <file>: reports and returns 1 if the file is missing or git would never commit it.
usable() {
  if [[ ! -f "$1" ]]; then report missing "$1" "${2:-run apply}"; return 1; fi
  if git check-ignore -q "$1" 2>/dev/null; then
    report edit "$1" "ignored by git, so it won't be committed; fix the ignore rule"; return 1
  fi
}

# Template lines a human or agent still has to fill in, if they are still there verbatim.
unfilled_lines() {
  # shellcheck disable=SC2016  # literal backtick
  grep -E '<|\(or `' "$HUB/templates/agents-template/AGENTS.md" | grep -vF 'Closes #<n>' \
    | grep -cFxf - "$1"
}

check_agents() {
  local n
  if usable AGENTS.md; then
    n="$(unfilled_lines AGENTS.md || true)"
    if (( n > 0 )); then report edit AGENTS.md "$n template line(s) still to fill in"
    elif ! grep -q 'white-oak-ai-hub/.*SDLC\.md' AGENTS.md; then report edit AGENTS.md "add the link to the SDLC guide"
    else report ok AGENTS.md "filled in"; fi
  fi
  if usable CLAUDE.md; then
    if [[ CLAUDE.md -ef AGENTS.md ]] || grep -Eq '^@(\./)?AGENTS\.md[[:space:]]*$' CLAUDE.md; then report ok CLAUDE.md "loads AGENTS.md"
    else report edit CLAUDE.md "move project facts to AGENTS.md and add the line @./AGENTS.md"; fi
  fi
  if usable .gemini/settings.json; then
    if grep -qF 'AGENTS.md' .gemini/settings.json; then report ok .gemini/settings.json "loads AGENTS.md"
    else report edit .gemini/settings.json "add AGENTS.md to context.fileName"; fi
  fi
}

check_skills() {
  local s dir
  for s in $SKILL_LIST; do
    dir=".claude/skills/$s"
    if usable "$dir/SKILL.md"; then
      report ok "$dir" "version $(cat "$dir/VERSION" 2>/dev/null || echo unknown)"
    fi
  done
}

# The checks the committed ruleset requires, one per line.
required_checks() {
  jq -r '.rules[]? | select(.type == "required_status_checks") | .parameters.required_status_checks[].context' \
    .github/rulesets/main.json 2>/dev/null || echo '(unreadable JSON)'
}

# True if the ruleset requires a job from one of the files on stdin. Someone naming a job in
# `rulesets --checks` is what confirms that the workflow really builds or tests the project.
ci_is_required() {
  local f need
  [[ -f .github/rulesets/main.json ]] || return 1
  need="$(required_checks)"
  while IFS= read -r f; do
    if job_names "$f" | grep -Fxq -f <(printf '%s\n' "$need"); then return 0; fi
  done
  return 1
}

check_ci() {
  local ci f todo=""
  ci="$(project_ci)"
  if [[ -n "$ci" ]]; then
    while IFS= read -r f; do
      if grep -qF "$TODO_MARK" "$f"; then todo="$f"; fi
    done <<<"$ci"
    if [[ -n "$todo" ]]; then report edit "$todo" "replace the $TODO_MARK steps with real commands"
    elif ci_is_required <<<"$ci"; then report ok "pull request CI" "$(tr '\n' ' ' <<<"$ci")"
    else report edit "pull request CI" "confirm this builds and tests the project, then require its jobs with rulesets; if it doesn't, use apply --add-ci: $(tr '\n' ' ' <<<"$ci")"; fi
  elif [[ -f .github/workflows/ci.yml ]]; then
    report edit .github/workflows/ci.yml "exists but doesn't run on pull_request"
  else
    report missing .github/workflows/ci.yml "run apply"
  fi

  if has_secret_scan; then report ok "secret scan" "runs on pull requests"
  elif [[ -f .github/workflows/secrets.yml ]]; then report edit .github/workflows/secrets.yml "exists but doesn't scan pull requests"
  else report missing .github/workflows/secrets.yml "run apply"; fi
}

check_ai_review() {
  local f=.github/workflows/ai-review.yml path
  usable "$f" || return 0
  path="$(sed -n 's/^[[:space:]]*SKILL_PATH:[[:space:]]*//p' "$f" | head -n 1)"
  if [[ -z "$path" ]]; then report ok "$f" "custom workflow, no SKILL_PATH"
  elif [[ -f "$path/agents/senior-code-reviewer.md" && -x "$path/scripts/post-review.sh" ]]; then report ok "$f" "reviewer at $path"
  else report edit "$f" "SKILL_PATH is $path, which has no reviewer"; fi
}

changelog() { find . -maxdepth 1 -iname 'changelog*' | sed 's#^\./##' | sort | head -n 1; }

check_misc() {
  local log committed
  log="$(changelog)"
  if [[ -z "$log" ]]; then report missing CHANGELOG.md "run apply"
  elif grep -Eiq '^##[[:space:]]+\[?unreleased' "$log"; then report ok "$log" "has an Unreleased section"
  else report edit "$log" "add a '## [Unreleased]' section"; fi

  if local_config_ignored; then report ok .gitignore "ignores environment.local.yaml"
  else report missing .gitignore "environment.local.yaml isn't ignored; run apply"; fi
  if env_ignored && dev_vars_ignored; then report ok .gitignore "ignores local secret files (.env, .dev.vars)"
  else report missing .gitignore "local secret files (.env, .dev.vars) aren't all ignored; run apply"; fi
  # Not an open item: some frameworks commit a .env of defaults on purpose.
  committed="$(git -c core.quotePath=false ls-files | grep -E '(^|/)\.(env|dev\.vars)(\.[^/]*)?$' \
    | grep -Ev '\.(example|sample|template)$' | tr '\n' ' ' || true)"
  if [[ -n "$committed" ]]; then report ok "committed env files" "confirm they hold no secrets: $committed"; fi
}

# ignored <name>: true if the repository's own rules ignore a file of that name at any
# depth. Probes a path that doesn't exist, because git refuses to answer for one behind a
# symlink, which .claude or a skill folder can be. Rules in the user's global ignore file or
# .git/info/exclude don't count: they don't protect anyone else.
ignored() {
  local path=".repo-init-probe/$1" rule
  git -c core.excludesFile=/dev/null check-ignore -q "$path" || return 1   # -v alone also matches negations
  rule="$(git -c core.excludesFile=/dev/null check-ignore -v "$path")"
  [[ "${rule%%:*}" != *info/exclude ]]
}

local_config_ignored() { ignored config/environment.local.yaml; }
env_ignored() { ignored .env && ignored .env.local; }
dev_vars_ignored() { ignored .dev.vars && ignored .dev.vars.local; }

check_rulesets() {
  local f=.github/rulesets/main.json known need bad=""
  if usable "$f" "run rulesets once the CI jobs are final"; then
    known="$(pr_checks)"
    while IFS= read -r need; do
      [[ -z "$need" ]] || grep -Fxq -- "$need" <<<"$known" || bad="$bad '$need'"
    done <<<"$(required_checks)"
    if [[ -n "$bad" ]]; then report edit "$f" "requires checks no pull request job reports:$bad; every merge would block"
    else report ok "$f" "required checks match the CI jobs"; fi
  fi
  if usable .github/rulesets/tags.json "run rulesets once the CI jobs are final"; then
    report ok .github/rulesets/tags.json "present"
  fi
}

run_check() {
  check_agents
  check_skills
  check_ci
  check_ai_review
  check_misc
  check_rulesets
  echo
  if (( open_items )); then echo "$open_items item(s) to do."; else echo "Everything a script can check is in place."; fi
}

# --- apply -----------------------------------------------------------------------------

exists() { [[ -e "$1" || -L "$1" ]]; }

# put <path>: write stdin to a path that doesn't exist yet.
put() {
  if exists "$1"; then echo "kept     $1"; cat >/dev/null; return 0; fi
  mkdir -p "$(dirname "$1")"
  cat >"$1"
  echo "created  $1"
}

hub_version() {
  local v tag sha
  v="v$(tr -d '[:space:]' <"$HUB/VERSION" 2>/dev/null || true)"
  if tag="$(git -C "$HUB" describe --tags --exact-match 2>/dev/null)"; then echo "$tag"
  elif sha="$(git -C "$HUB" rev-parse --short HEAD 2>/dev/null)"; then echo "$v+$sha"
  else echo "$v"; fi
}

install_skill() {
  local name="$1" dest=".claude/skills/$1" stage
  if exists "$dest"; then echo "kept     $dest"; return 0; fi
  mkdir -p .claude/skills
  stage="$(mktemp -d .claude/skills/.repo-init.XXXXXX)"
  cp -R "$HUB/skills/$name" "$stage/$name"
  # Never carry over someone's local config.
  find "$stage" \( -name .gitkeep -o -name .DS_Store -o -name '*.local.*' \) -type f -exec rm -f {} +
  # Skills call this helper; the packaged zips include it the same way.
  mkdir -p "$stage/$name/scripts"
  if [[ ! -f "$stage/$name/scripts/setup-environment.sh" ]]; then
    cp "$HUB/scripts/setup-environment.sh" "$stage/$name/scripts/"
  fi
  hub_version >"$stage/$name/VERSION"
  mv "$stage/$name" "$dest"
  rmdir "$stage"
  echo "created  $dest"
}

# The hub's own `secrets` job, as a standalone workflow.
secrets_workflow() {
  local job
  job="$(awk '/^  secrets:/ { on = 1; print; next } /^  [^ #]/ { on = 0 } on { print }' "$HUB/.github/workflows/ci.yml" \
    | sed 's/ --config \.gitleaks\.toml//')"   # gitleaks finds .gitleaks.toml itself, if there is one
  grep -q 'gitleaks git' <<<"$job" || die "can't find the secrets job in the hub's ci.yml"
  cat <<YAML
name: Secrets

on:
  pull_request:
  push:
    branches: [$BRANCH]

permissions:
  contents: read

jobs:
$job
YAML
}

run_apply() {
  local t="$HUB/templates/agents-template" s secrets review
  # Build the derived files first, so a broken hub stops the run before anything is written.
  secrets="$(secrets_workflow)"
  review="$(sed 's#^\([[:space:]]*SKILL_PATH:\).*#\1 .claude/skills/pr-workflow#' "$HUB/.github/workflows/ai-review.yml")"

  echo "default branch: $BRANCH (change with --default-branch)"
  put AGENTS.md <"$t/AGENTS.md"
  put CLAUDE.md <"$t/CLAUDE.md"
  put .gemini/settings.json <"$t/.gemini/settings.json"
  for s in $SKILL_LIST; do install_skill "$s"; done

  if ! $ADD_CI && [[ -n "$(project_ci)" ]]; then echo "kept     existing pull request CI"
  else sed "s#DEFAULT_BRANCH#$BRANCH#" "$skill_dir/assets/workflows/ci.yml" | put .github/workflows/ci.yml; fi
  if has_secret_scan; then echo "kept     existing secret scan"
  else put .github/workflows/secrets.yml <<<"$secrets"; fi

  if exists .claude/skills/pr-workflow; then put .github/workflows/ai-review.yml <<<"$review"
  else echo "skipped  .github/workflows/ai-review.yml (needs the pr-workflow skill)"; fi

  if [[ -n "$(changelog)" ]]; then echo "kept     $(changelog)"
  else put CHANGELOG.md <"$skill_dir/assets/CHANGELOG.md"; fi

  if ! local_config_ignored; then
    append_ignore '# Local skill configuration (setup-environment.sh)' 'environment.local.yaml'
  fi
  # Separate blocks: a second .env.* would override a project's own exceptions.
  if ! env_ignored; then
    append_ignore '# Local secret files' .env '.env.*' '!.env.example' '!.env.sample' '!.env.template'
  fi
  if ! dev_vars_ignored; then
    append_ignore '# Local secret files (Cloudflare)' .dev.vars '.dev.vars.*' '!.dev.vars.example'
  fi
}

append_ignore() {  # append_ignore <line>...
  if [[ -s .gitignore && -n "$(tail -c 1 .gitignore)" ]]; then echo >>.gitignore; fi
  printf '%s\n' "$@" >>.gitignore
  echo "appended .gitignore ($1)"
}

# --- rulesets --------------------------------------------------------------------------

run_rulesets() {
  local list known c f json
  command -v jq >/dev/null || die "rulesets needs jq"
  list="$(split "$CHECKS")"
  [[ -n "$list" ]] || die "pass --checks with the CI jobs to require, for example --checks checks,tests,secrets"
  known="$(pr_checks)"
  while IFS= read -r c; do
    grep -Fxq -- "$c" <<<"$known" || die "no pull request job reports a check named '$c'. Found: $(tr '\n' ' ' <<<"$known")"
  done <<<"$list"
  for f in main tags; do
    if exists ".github/rulesets/$f.json" && ! $FORCE; then die ".github/rulesets/$f.json exists; pass --force to rewrite both"; fi
  done
  json="$(jq -R . <<<"$list" | jq -s --slurpfile base "$HUB/templates/sdlc/main-ruleset.json" '
    map({context: ., integration_id: 15368}) as $checks
    | $base[0]
    | (.rules[] | select(.type == "required_status_checks") | .parameters.required_status_checks) = $checks')"
  mkdir -p .github/rulesets
  printf '%s\n' "$json" >.github/rulesets/main.json
  cat "$HUB/templates/sdlc/tags-ruleset.json" >.github/rulesets/tags.json
  echo "wrote    .github/rulesets/main.json (requires: $(tr '\n' ' ' <<<"$list"))"
  echo "wrote    .github/rulesets/tags.json"
}

case "$cmd" in
  check) command -v jq >/dev/null || die "check needs jq"
         run_check; (( open_items == 0 )) || exit 1 ;;
  apply) command -v jq >/dev/null || die "apply needs jq"
         run_apply; echo; run_check ;;
  rulesets) run_rulesets ;;
esac
