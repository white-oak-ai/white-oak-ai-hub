# Tests

A [bats](https://bats-core.readthedocs.io/) suite for the skill scripts that write to
GitHub (claiming, releasing and closing issues, and waiting for checks and merging PRs),
and for release-brief's read-only scripts, which must never write.
It runs in CI with no GitHub token.

```bash
sudo apt-get install bats   # or: brew install bats-core
bats tests/
```

## How it works

`helpers/common.bash` puts `helpers/bin` first on `PATH`, so the scripts call a fake
`gh` (and a no-op `sleep`). Each test runs in a throwaway git repo whose origin is
`acme/widgets`.

The fake `gh` only supports `gh api`. It answers each call from a fixture keyed by method
and path, and logs every call to `$GH_LOG`, so a test can check what the script read and,
more importantly, what it wrote or didn't write.

```bash
fixture GET "$REPO/issues/9" '{"state":"open","assignees":[],"labels":[]}'
fixture_error GET "$REPO/labels/in-progress"   # this call fails (like a 404)
run "$IW/claim-issue.sh" 9
[ "$status" -eq 0 ]
assert_called "POST $REPO/issues/9/labels labels[]=in-progress"
assert_no_writes        # nothing but GETs (and GraphQL reads) were made
```

With no fixture, a read fails like a 404 and a write answers `{}`. Bodies sent with
`-F body=@file` are collected in `$GH_LOG.bodies`.

## Adding tests

Put tests for another skill's scripts in `tests/<skill>.bats`. For each script, cover
every documented exit code, and for each refusal assert `assert_no_writes`.
