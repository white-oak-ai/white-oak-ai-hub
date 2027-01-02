#!/usr/bin/env bats
# scripts/package-skill.sh: the zips work on their own, outside the hub.

load helpers/common

setup() {
  setup_fake_gh
  command -v unzip >/dev/null || skip "unzip isn't installed"
  hub="$BATS_TEST_TMPDIR/hub"   # the script writes to dist/ next to itself, so use a copy
  mkdir -p "$hub/skills"
  cp -R "$HUB_ROOT/scripts" "$hub/scripts"
  cp -R "$HUB_ROOT/skills/issue-workflow" "$hub/skills/issue-workflow"
}

@test "package: setup-environment.sh --init works from a packaged skill" {
  "$hub/scripts/package-skill.sh" issue-workflow
  unzip -q "$hub/dist/issue-workflow.zip"
  [ ! -e issue-workflow/config ]
  run issue-workflow/scripts/setup-environment.sh --init --yes
  [ "$status" -eq 0 ]
  grep -q 'default_repo: "acme/widgets"' issue-workflow/config/environment.local.yaml
  # --check needs PyYAML, which macOS runners don't have.
  python3 -c 'import yaml' 2>/dev/null || skip "PyYAML isn't installed"
  run issue-workflow/scripts/setup-environment.sh --check
  [ "$status" -eq 0 ]
}
