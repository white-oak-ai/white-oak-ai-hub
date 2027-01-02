# Changelog

All notable changes to the skills in this repository are recorded here. The format
follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the repository
uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html) as described in
[docs/RELEASING.md](docs/RELEASING.md).

One version covers every skill in the repository. Each entry names the skill it
touches, so you can see whether a release affects the skills you use.

Entries marked **Breaking** need action from repositories that use the skill.

## [Unreleased]

### Fixed

- **All skills:** `setup-environment.sh --init` works from a packaged or installed skill. It failed because the skill has no `config/` folder (#69).
- **`pr-workflow`:** on GitHub, `merge-pr.sh` no longer says checks are failing when one is only still running. It now names the failed or running checks (#71).
- **`issue-workflow`:** on macOS bash 3.2, `delete-pr-branch.sh` reported "bad substitution" and skipped the check that the PR branch isn't in a fork before deleting. It now checks on every bash, and keeps the branch unless the repository matches (#64).
- **`quality-audit`:** `detect-stack.sh` and `create-github-issues.sh` run on macOS bash 3.2 (#64).
- **`pr-workflow`:** `reviewer-chain.sh` no longer fails on bash 3.2 when the saved fallback list holds only blank entries (#64).
- **CI:** `scripts/validate.sh` no longer prints a padded line count on macOS (#64).
- **CI:** the test suite also runs on macOS with bash 3.2 (#64).
- **`ios-asc-release`:** the workflows, `SKILL.md` and CLI reference used `asc` commands and flags that the current CLI rejects, so uploads, TestFlight distribution and App Store submission failed. **Breaking:** projects scaffolded earlier need the three workflows re-copied (#63).

### Added

- **`repo-init`:** new skill that sets up a new or existing repository for agentic development. It audits the repository against the SDLC starter checklist, adds only what is missing, and lists the settings a human has to change (#67).
- **`repo-init`:** keeps local secret files (`.env`, `.dev.vars`) out of git, asks to confirm any that are already committed, and lists the local files a published repository must not serve (#70).
- **README:** documents keeping symlinked skills current after `git pull` with a sync script and git hooks (#57).
- **`ios-asc-release`:** **Breaking** for newly scaffolded or re-copied workflows: the App Store release stops while issues labeled `bug` or `user-reported` are open (new `check-release-issues.sh`, `release_override` input, `RELEASE_BLOCKER_LABELS` and `RELEASE_OVERRIDE_ACTORS` variables). The skill also reviews TestFlight feedback, crashes and App Store reviews before a release (#61).
- **`issue-workflow`:** deletes the PR's remote branch when it closes an issue out, new `delete-pr-branch.sh` (`close-issue.sh --keep-branch` opts out). It skips forks, the default and base branches, and branches other open PRs use, and does nothing if the repository already deleted it (#59).
- **SDLC guide:** a release-tag ruleset template (`templates/sdlc/tags-ruleset.json`) and the repository settings every public White Oak AI repository applies (#51).
- **`issue-workflow`:** renames the chat to `#<n> <issue title>` once it claims an issue (not when running as a delegated worker), so sessions are easy to tell apart (#53).
- **CI:** `scripts/validate.sh` now fails when a `SKILL.md` is over 500 lines and suggests moving the material into `references/` (#12).

## [1.0.0] - 2026-12-10

First tagged release. It records the skills as they stand on `main` so that
consuming repositories have a version to pin. Before this release, everyone tracked
`main` directly.

### Skills in this release

| Skill | What it does |
|---|---|
| `pr-workflow` | Opens a PR, has an independent AI reviewer (Claude, Codex, Gemini or Copilot) review it, fixes comments for up to 3 rounds, then merges once CI passes. |
| `issue-workflow` | Ranks open issues by value versus risk, checks readiness, claims one, implements it, ships it through `pr-workflow` and closes it out. |
| `bug-sweep` | Works through open bugs one at a time with `issue-workflow` subagents, and backports merged fixes to release branches. |
| `feature-to-issues` | Turns a feature idea into a product and technical design, then files grouped implementation issues. |
| `resolve-parent-issue` | Executes the child issues of a parent issue or epic by delegating each to an `issue-workflow` subagent. |
| `quality-audit` | Audits a codebase for test, tooling and process gaps and files each one as a ticket in the team's tracker. |
| `sdlc-kpis` | Reports five delivery KPIs (deployment frequency, lead time, change failure rate, time to restore, review wait) as HTML and Markdown. |
| `ios-asc-release` | Scaffolds and runs iOS release pipelines (TestFlight internal and external, App Store) on GitHub Actions or Forgejo Actions with the `asc` CLI. |
| `release-brief` | Writes a plain-language brief of an app's versions from its repo history: each version's goal, what shipped and how its quality improved, backed by issue and PR numbers. |
| `example-skill` | Reference layout for new skills. Not meant to be installed. |

### Versioning

- `VERSION` file, `CHANGELOG.md` and [docs/RELEASING.md](docs/RELEASING.md): the
  hub now has releases you can pin (#38).
- `scripts/package-skill.sh` writes a `VERSION` file into each skill zip, and builds
  from a copy so the skill folder is never modified (#38).
- `.github/workflows/release.yml` publishes a GitHub Release with one zip per skill
  when a `vX.Y.Z` tag is pushed (#38).

### Changes since the repository started (2026-11-22)

These were never released separately. They are listed so that anyone who copied a
skill before 1.0.0 can tell what changed.

#### Added

- `pr-workflow`: the skill, with a senior code reviewer agent (2026-11-22).
- `pr-workflow`: choose the reviewer AI once and remember it (2026-11-22).
- `pr-workflow`: fall back automatically when the chosen reviewer can't run (2026-11-22).
- `issue-workflow`: the skill (2026-11-23).
- `quality-audit`: the skill (2026-11-24).
- `sdlc-kpis`: the skill (2026-11-24).
- All skills: environment configuration and first-run setup wizard,
  `scripts/setup-environment.sh` (#22, 2026-11-24).
- `ios-asc-release`: the skill (#24, 2026-11-27).
- `ios-asc-release`: automated git release tags and GitHub releases (#25, 2026-11-27).
- `ios-asc-release`: support for Forgejo Actions alongside GitHub Actions (#30, 2026-12-05).
- `ios-asc-release`: record which version each release channel carries (#31, 2026-12-05).
- `feature-to-issues` and `resolve-parent-issue`: the skills (2026-12-05).
- `bug-sweep`: the skill (#34, 2026-12-07).
- `release-brief`: the skill (#42, 2026-12-11).

#### Changed

- **Breaking** `pr-workflow`: merges the PR itself once the reviewer approves, every
  thread is resolved and CI passes. Previously it always left the PR open. Turn it off
  with `reviewer-config.sh set-auto-merge off` (#3, 2026-11-22).
- `pr-workflow`: always turns on auto-fix after opening or picking up a PR (#27, 2026-11-29).
- `pr-workflow`: cleans up local branches after a PR merges (#29, 2026-12-05).
- `ios-asc-release`: bumps `develop` to the next version after an App Store release
  (#26, 2026-11-29).
- `bug-sweep`: reads each release branch's version from the branch instead of
  assuming it (#34, 2026-12-07).
- `issue-workflow` and `bug-sweep`: backports cherry-pick the merged commits and never
  re-implement the fix (#36, 2026-12-08).

#### Fixed

- `pr-workflow`: `reviewer-config.sh` reads `auto_merge=false` correctly (2026-11-22).
- `sdlc-kpis`: shellcheck SC2015 in `collect.sh` (#21, 2026-11-24).

[Unreleased]: https://github.com/white-oak-ai/white-oak-ai-hub/compare/v1.0.0...HEAD
[1.0.0]: https://github.com/white-oak-ai/white-oak-ai-hub/releases/tag/v1.0.0
