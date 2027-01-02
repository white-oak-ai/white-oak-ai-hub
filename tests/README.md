# Tests

A [bats](https://bats-core.readthedocs.io/) suite for the skill scripts that write to
GitHub (claiming, releasing and closing issues, and waiting for checks and merging PRs),
for release-brief's read-only scripts, which must never write, for ios-asc-release's release check,
for repo-init, which must never overwrite a file, and for the packaged zips.
It runs in CI with no GitHub token, on Linux and again on macOS with `/bin/bash` 3.2, so keep
the scripts and test helpers free of bash 4 syntax (`${var,,}`, `declare -A`, `mapfile`). Bash 3.2 also ignores a failed `[[ ]]` that isn't the
last command of a test, so the Linux run is the one that catches those.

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

### Other git hosts

`pr-workflow-providers.bats` covers pr-workflow on GitLab, Bitbucket Cloud and Azure
DevOps. Those providers call the host's REST API with `curl`, so `helpers/bin` also has a
fake `curl`. It logs to the same `$GH_LOG` (as `<METHOD> <path?query>`, without the host)
and collects JSON bodies in `$GH_LOG.bodies`, so `assert_called` and `assert_no_writes`
work the same way.

```bash
use_remote https://gitlab.com/acme/widgets.git     # switch the test repo's host
cfixture GET "api/v4/projects/acme%2Fwidgets/merge_requests/5" '{"sha":"…"}'
cfixture PUT "api/v4/projects/acme%2Fwidgets/merge_requests/5/merge" '{"message":"…"}' 409
sent_bodies | tail -1 | jq -e '.sha == "…"'          # what the last write sent
```

## Adding tests

Put tests for another skill's scripts in `tests/<skill>.bats`. For each script, cover
every documented exit code, and for each refusal assert `assert_no_writes`.
