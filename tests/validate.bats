#!/usr/bin/env bats
# scripts/validate.sh: frontmatter and size checks on every skills/*/SKILL.md.
# Each test copies the script into a throwaway tree, so root resolves to that tree.

setup() {
  ROOT="$BATS_TEST_TMPDIR/hub"
  mkdir -p "$ROOT/scripts" "$ROOT/skills"
  cp "$BATS_TEST_DIRNAME/../scripts/validate.sh" "$ROOT/scripts/validate.sh"
}

# make_skill <name> <body-lines>: a valid skill whose file is <body-lines> lines longer
# than its 4-line frontmatter.
make_skill() {
  mkdir -p "$ROOT/skills/$1"
  {
    printf -- '---\nname: %s\ndescription: A test skill.\n---\n' "$1"
    for ((i = 0; i < $2; i++)); do echo "line $i"; done
  } >"$ROOT/skills/$1/SKILL.md"
}

@test "validate: a skill at the 500-line limit passes" {
  make_skill small 496
  [ "$(wc -l <"$ROOT/skills/small/SKILL.md")" -eq 500 ]
  run "$ROOT/scripts/validate.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"✓ small"* ]]
}

@test "validate: a skill over 500 lines fails and suggests references/" {
  make_skill big 497
  [ "$(wc -l <"$ROOT/skills/big/SKILL.md")" -eq 501 ]
  run "$ROOT/scripts/validate.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"✗ big: SKILL.md is 501 lines (limit 500)"* ]]
  [[ "$output" == *"references/"* ]]
}

@test "validate: an oversized skill doesn't fail the skills next to it" {
  make_skill big 600
  make_skill small 10
  run "$ROOT/scripts/validate.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"✓ small"* ]]
  [[ "$output" != *"✓ big"* ]]
}
