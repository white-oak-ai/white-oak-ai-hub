# Bug sweep settings

`bug-sweep` reads the shared environment configuration (see
`config/environment.example.yaml` at the hub root) plus an optional `bug_sweep` block.
Copy this to `environment.md` next to it, or add the block to
`config/environment.local.yaml`.

```yaml
bug_sweep:
  label: "bug"
  worker_model: "sonnet"      # opus | sonnet | haiku
  worker_effort: "medium"     # low | medium | high | xhigh | max
  concurrency: 1              # >1 needs isolated worktrees
  backport: "ask"             # always | ask | never
  release_branches:
    - branch: "main"
      # Where the branch's version lives. The sweep reads the version from here each
      # run; it never assumes one. Omit to auto-detect.
      version_file: "project.yml"
```

## Example: an app with a working branch and a release branch

In a repo where `dev` is the working branch (PRs go there) and `main` carries the
previous release for external testers, set the repo's `default_branch: "dev"` and list
`main` under `release_branches`. Fixes land in `dev`; backports go to `main` only for
bugs that exist in that release's code. The sweep reads `main`'s version (for example
`MARKETING_VERSION` in `project.yml`) at the start of each sweep, because the owner moves
`main` to a new version from time to time. The repo's AGENTS.md still decides build
commands, labels and when a PR may merge.
