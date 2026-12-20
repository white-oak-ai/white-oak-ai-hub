#!/usr/bin/env bats
# check-plugin.sh keeps the plugin's skill list in step with skills/.

load helpers/common

setup() {
  HUB="$BATS_TEST_TMPDIR/hub"
  mkdir -p "$HUB/scripts" "$HUB/.claude-plugin" "$HUB"/skills/{alpha,beta,example-skill}
  cp "$HUB_ROOT/scripts/check-plugin.sh" "$HUB/scripts/"
  echo '{"name":"hub"}' >"$HUB/.claude-plugin/plugin.json"
}

list_skills() {
  printf '{"name":"m","plugins":[{"name":"hub","source":"./","skills":%s}]}' "$1" \
    >"$HUB/.claude-plugin/marketplace.json"
}

@test "check-plugin: the hub's own manifests pass" {
  run "$HUB_ROOT/scripts/check-plugin.sh"
  [ "$status" -eq 0 ]
}

@test "check-plugin: passes when every skill but example-skill is listed" {
  list_skills '["./skills/alpha","./skills/beta"]'
  run "$HUB/scripts/check-plugin.sh"
  [ "$status" -eq 0 ]
}

@test "check-plugin: fails when a skill isn't listed" {
  list_skills '["./skills/alpha"]'
  run "$HUB/scripts/check-plugin.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"./skills/beta isn't in"* ]]
}

@test "check-plugin: fails when a listed skill doesn't exist" {
  list_skills '["./skills/alpha","./skills/beta","./skills/gone"]'
  run "$HUB/scripts/check-plugin.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"lists ./skills/gone"* ]]
}

@test "check-plugin: fails when example-skill is listed" {
  list_skills '["./skills/alpha","./skills/beta","./skills/example-skill"]'
  run "$HUB/scripts/check-plugin.sh"
  [ "$status" -eq 1 ]
}

@test "check-plugin: fails when marketplace.json is missing" {
  run "$HUB/scripts/check-plugin.sh"
  [ "$status" -eq 1 ]
}
