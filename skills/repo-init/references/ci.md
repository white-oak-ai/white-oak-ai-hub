# Filling in CI

`apply` writes `ci.yml` with two jobs that fail on purpose. Replace each
`repo-init:todo` step, and delete its comment, with commands you have run locally.

## Rules

- Prefer commands the project already has (`package.json` scripts, `Makefile`) to new ones.
- `checks` builds and lints. `tests` runs offline, with no tokens.
- Use the toolchain version the project pins (`.nvmrc`, `engines`, `requires-python`,
  `go.mod`). Install from the lockfile.
- Don't add a linter or test framework as part of the setup. Report the gap instead.
- Don't put `paths:` or `branches:` filters on the `pull_request` trigger of a required
  job. When the filter skips the workflow, the check never reports and the PR can't merge.
- With a matrix, GitHub reports one check per combination (`tests (20)`), so the ruleset
  can't name the job. A job that calls a reusable workflow has the same problem
  (`call / build`). Add a final job with `if: always()` that `needs` it and fails unless
  its result is `success`, and require that one. Without `if: always()`, a failed matrix
  skips the final job, and GitHub counts a skipped check as passing.
- Keep `permissions: contents: read`.

## Common stacks

| Stack | Setup | `checks` | `tests` |
|---|---|---|---|
| Node | `actions/setup-node` with `cache: npm` | `npm ci`, `npm run lint`, `npm run build` | `npm ci`, `npm test` |
| Python (uv) | `astral-sh/setup-uv` | `uv sync --locked`, `uv run ruff check .` | `uv run pytest` |
| Python (pip) | `actions/setup-python` with `cache: pip` | `pip install -r requirements.txt`, the project's linter | `pytest` |
| Go | `actions/setup-go` with `go-version-file: go.mod` | `go vet ./...`, `go build ./...` | `go test ./...` |
| Rust | preinstalled `rustup` | `cargo clippy --locked -- -D warnings` | `cargo test --locked` |
| Swift / iOS | `runs-on: macos-latest` | `xcodebuild build` for the simulator, signing off | `xcodebuild test` on a simulator |
| Shell | preinstalled `shellcheck` | `git ls-files -z '*.sh' \| xargs -0 shellcheck` | `bats tests/` |
| Static site | none | the host's build or dry run, such as `npx wrangler deploy --dry-run` | remove the job unless there are tests |

These are starting points. Look up the current major version of each action instead of
copying one from memory.

## Existing CI

- The secret scan is a separate workflow, so it can sit next to any existing CI.
- Keep existing job names. Pass them to `rulesets --checks` rather than renaming them.
- A deploy workflow that only runs on `push` isn't pull request CI, and `apply` adds
  `ci.yml` next to it. If a push-only `ci.yml` is already there, `apply` keeps it: add the
  `pull_request` trigger, after checking that no step deploys or needs a secret.
