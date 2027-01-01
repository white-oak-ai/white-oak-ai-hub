# White Oak AI SDLC

This is how software is built, reviewed, shipped and measured in every White Oak AI
repository. It is written for AI agents (Claude Code, Codex, Gemini and others) working
in those repositories. Humans can read it too, but every rule here is meant to be
followed by an agent without further instruction.

The lifecycle itself lives in this hub as skills under [`skills/`](../skills). This page
says which skill runs each stage, what must be true before a stage is done, and which
rules no stage may break.

## How to apply this guide

- Read this page before starting work in any White Oak AI repository.
- The repository's own `AGENTS.md` adds project facts (build commands, code map,
  invariants). Where it is stricter than this page, follow it. Where it is looser, follow
  this page unless a human in the current session tells you otherwise.
- A human's instruction in the current session overrides this page, except the rules
  marked **(never)**, which need the human to restate the exception explicitly.
- If a rule can't be followed (missing access, a check that can't run, a required skill
  that isn't installed), stop and tell the human what is blocked. Do not work around it.

## Hard rules

1. **Issue first.** Every change starts from an issue in the project's tracker that states
   the outcome and how to verify it. Reuse an existing issue if one covers the work.
   Create one if none does, before writing code.
2. **Issue state tells the truth.** Claim an issue (assignee, `in-progress` label, comment)
   only after its readiness check passes. If you stop before the PR merges, comment where
   things stand or release the claim. Never leave an issue `in-progress` with nobody on it.
3. **Never commit to the default branch. (never)** Work on a branch named
   `<type>/<issue>-<slug>`, where type is `feat`, `fix`, `docs`, `chore` or `release`
   (for example `fix/52-login-timeout`). Use `conventions.branch_pattern` from
   `config/environment.local.yaml` if the repository sets one.
4. **Every change goes through a pull request** that links its issue (`Closes #<n>`).
   One issue per PR. File follow-ups and newly found bugs as new issues instead of
   growing the PR.
5. **Every PR is reviewed before merge.** Run [`pr-workflow`](../skills/pr-workflow/SKILL.md),
   which has an independent AI reviewer approve it (at most 3 rounds). PRs made by hand
   are reviewed by the AI review Action (see [Rules each repository copies](#rules-each-repository-copies)).
   Never merge a PR that has no review.
6. **Merge only when green. (never)** All required checks pass and every review thread is
   resolved. Never skip, disable, delete or mark as expected-to-fail a test or check to get
   a green build. Never bypass the branch ruleset, force-push or delete the default branch.
7. **No secrets in the repository. (never)** No API keys, tokens, passwords or private keys
   in code, config, fixtures or commit messages. Use CLI logins (`gh auth login`) or
   environment variables. If the `secrets` check or you find one, stop, tell the human it
   must be rotated, and do not try to rewrite history yourself.
8. **Tests come with the change.** A fix adds a test that fails without it. A feature adds
   tests for its acceptance criteria. Docs-only and CI-only changes are exempt.
9. **Ask before anything that can't be undone.** Get the human's go-ahead in the current
   session before: pushing a release tag, deploying to production, submitting to the App
   Store or another store, changing branch rulesets or repository settings, deleting
   branches you didn't create, or deleting data.
10. **GitHub through REST.** In Claude Code cloud sessions use `gh api` (REST). `gh pr`,
    `gh issue` and `gh repo view` use GraphQL, which is blocked there. The skill scripts
    already follow this.

## The lifecycle

Each stage names the skill that runs it and the exit criteria that must hold before the
next stage starts.

| # | Stage | Skill | Done when |
|---|---|---|---|
| 1 | Plan | [`feature-to-issues`](../skills/feature-to-issues/SKILL.md) | A parent issue holds the goal, design and feature-level acceptance criteria. Each child issue is one verifiable outcome with acceptance criteria and a verification method. Dependencies are linked. |
| 2 | Pick and claim | [`issue-workflow`](../skills/issue-workflow/SKILL.md) steps 1–4 | The issue passed the readiness check and is assigned, labeled `in-progress` and commented. |
| 3 | Build | `issue-workflow` step 5 | The change meets the acceptance criteria, tests are added or updated, and the repository's build, test and lint commands pass locally. |
| 4 | Review and merge | [`pr-workflow`](../skills/pr-workflow/SKILL.md) | The AI reviewer approved, every comment is fixed or answered, required checks are green, and the PR is merged. |
| 5 | Close out | `issue-workflow` step 7 | The issue is closed with a comment linking the merged PR, the `in-progress` label is removed, and the PR's branch is deleted. |
| 6 | Release | [`docs/RELEASING.md`](RELEASING.md) (pending hub PR #39) for skill and library repos; [`ios-asc-release`](../skills/ios-asc-release/SKILL.md) for iOS apps | A tag `vX.Y.Z` is on the default branch, the CHANGELOG has a dated section for it, and release notes are published. A human approved the tag (rule 9). |
| 7 | Measure | [`sdlc-kpis`](../skills/sdlc-kpis/SKILL.md), [`quality-audit`](../skills/quality-audit/SKILL.md), [`release-brief`](../skills/release-brief/SKILL.md) | See [KPIs](#kpis). |

Running stages in bulk:

- A whole epic: [`resolve-parent-issue`](../skills/resolve-parent-issue/SKILL.md) runs stages 2–5
  for each ready child, one `issue-workflow` worker per issue.
- Every open bug: [`bug-sweep`](../skills/bug-sweep/SKILL.md) runs stages 2–5 for each bug and
  can backport merged fixes to release branches by cherry-pick.

Which skill to use for a request:

| The human asks to... | Use |
|---|---|
| set up a repository for agents, or check its setup | `repo-init` |
| plan a feature, break it into tickets | `feature-to-issues` |
| work an issue, pick the next issue | `issue-workflow` |
| finish an epic or a parent issue | `resolve-parent-issue` |
| fix all the bugs | `bug-sweep` |
| open, review or ship a PR | `pr-workflow` |
| cut a release of the hub or a library | `docs/RELEASING.md` |
| ship an iOS build (TestFlight or App Store) | `ios-asc-release` |
| report on delivery health | `sdlc-kpis` |
| find quality gaps and file them | `quality-audit` |
| summarize versions for stakeholders | `release-brief` |

## Rules each repository copies

Every White Oak AI repository has these. The [starter checklist](#starter-checklist-for-a-new-repository)
sets them up.

### Default-branch ruleset

Import [`templates/sdlc/main-ruleset.json`](../templates/sdlc/main-ruleset.json) under
**Settings > Rules > Rulesets > New ruleset > Import a ruleset**. It sets:

| Setting | Value | Why |
|---|---|---|
| Target | default branch | |
| Pull request required | yes, 0 approvals | Solo developer plus AI review; the AI reviewer and required checks are the gate. Raise to 1 when a second human joins. |
| Review threads resolved | required | Every review comment gets an answer. |
| Merge methods | merge, squash | |
| Required checks | `checks`, `tests`, `secrets` | Rename to match the repository's CI job names. |
| Force push, deletion | blocked | |
| Bypass | repository admins, through a PR only | An admin can merge a PR in an emergency but can't push directly. |

Agents can't apply rulesets from a cloud session (rule 9, and the proxy blocks it).
Give the human the file and the import steps instead.

### Release-tag ruleset

Import [`templates/sdlc/tags-ruleset.json`](../templates/sdlc/tags-ruleset.json) the same
way. It targets `refs/tags/v*` and blocks creating, updating and deleting those tags for
everyone except repository admins, who bypass it. That keeps the rule that tags are never
moved or deleted, and means a release tag is pushed by a human admin, which backs up
rule 9. A repository whose CI creates the release tag itself (for example
`ios-asc-release`'s `appstore-release.yml`) must also add GitHub Actions (`Integration`,
id `15368`, bypass mode `always`) as a bypass actor, or CI's tag push is rejected.

### Required CI checks

CI runs on every pull request and every push to the default branch, with at least these
jobs:

| Job | Must do |
|---|---|
| `checks` | Build, lint and static checks for the stack (the hub validates `SKILL.md`, runs shellcheck and checks packaging). |
| `tests` | Run the test suite offline, with no tokens (the hub runs bats with a fake `gh`). |
| `secrets` | Scan the commit range for secrets with the gitleaks binary. Allow false positives in `.gitleaks.toml`. Don't use `gitleaks-action`: it needs a paid license for organization repositories. |

Copy the `tests` and `secrets` jobs from the hub's [`.github/workflows/ci.yml`](../.github/workflows/ci.yml)
and adapt the commands.

### AI review of hand-made pull requests

Copy `.github/workflows/ai-review.yml` from the hub and add an `ANTHROPIC_API_KEY` or
`CLAUDE_CODE_OAUTH_TOKEN` Actions secret. It reviews every non-draft PR that `pr-workflow`
isn't already reviewing and posts the result as a GitHub review. (Pending: added in
hub PR #40.)

### Versioning and changelog

Tag releases `vMAJOR.MINOR.PATCH` on the default branch, keep a `CHANGELOG.md` in
Keep a Changelog format, and add a line under `## [Unreleased]` in every PR that changes
behavior. Tags are never moved or deleted; a bad release is fixed by a new patch release.
The full procedure and bump rules are in [`docs/RELEASING.md`](RELEASING.md). (Pending:
added in hub PR #39.) iOS apps follow `ios-asc-release`, which tags and bumps versions
itself.

### Repository settings

- **Automatically delete head branches** on merge: on.
- Issues enabled, with an `in-progress` label (`issue-workflow` creates it if missing).

Public repositories also set these, because anyone can fork them and open pull requests:

- **Settings > Actions > General > Fork pull request workflows:** require approval for
  all external contributors.
- **Workflow permissions:** read repository contents only, and leave "Allow GitHub Actions
  to create and approve pull requests" off. A workflow that needs more asks for it in its
  own `permissions:` block.
- **Settings > Code security:** turn on secret scanning, push protection and Dependabot
  security updates. They are free for public repositories.
- Never trigger a workflow that uses secrets with `pull_request_target`, and skip fork PRs
  in any workflow that needs a secret (the hub's `ai-review.yml` does this).
- Require two-factor authentication for the organization (an owner sets this under
  organization settings).

### Agent instructions

Each repository has an `AGENTS.md` built from [`templates/agents-template/`](../templates/agents-template)
and a `CLAUDE.md` containing `@./AGENTS.md`, so Claude Code loads the same rules other
agents read. `AGENTS.md` links to this guide.

## KPIs

Run `sdlc-kpis` monthly for each active repository (30-day window) and compare with the
previous month. Definitions are in [`skills/sdlc-kpis/references/kpis.md`](../skills/sdlc-kpis/references/kpis.md);
a repository can override targets in `.sdlc-kpis.json`.

| KPI | Measures | On track | Act now |
|---|---|---|---|
| Deployment frequency | releases or production deploys per week | 5+ | under 1 |
| Lead time for changes | median first commit to merge | ≤ 24 h | over 7 days |
| Change failure rate | % of merged PRs that are reverts or hotfixes | ≤ 15% | over 30% |
| Time to restore | median bug or incident open to closed | ≤ 24 h | over 7 days |
| Review wait time | median PR opened to first human review | ≤ 4 h | over 24 h |
| Review coverage | % of merged PRs with a human or AI review before merge | ≥ 95% | under 80% |

Review coverage arrives with hub PR #40.

Rules for agents working with the KPIs:

- Never change how work is done to move a number (splitting PRs to cut lead time,
  relabeling bugs, skipping reviews). Fix the process the number points to.
- Report system health, never individual performance.
- For the first "act now" KPI, offer to file its top action as an issue.

Other cadences:

- `quality-audit`: quarterly, and when a repository is adopted. File its findings as issues.
- `release-brief`: when a human asks for a version history or stakeholder summary.

## Starter checklist for a new repository

Run [`repo-init`](../skills/repo-init/SKILL.md) to work through this list, in a new
repository or one that is adopting this guide. It adds what is missing without overwriting
anything, opens one issue for the setup, and reports which items need the human (marked
**human**). Its `check` command shows where a repository stands.

- [ ] `AGENTS.md` from `templates/agents-template/AGENTS.md`, filled in (build, test and
      lint commands, code map, invariants), and `CLAUDE.md` with `@./AGENTS.md`.
- [ ] Hub skills installed for the repository (see the hub [README](../README.md#installing-skills)),
      pinned to a release tag once releases exist.
- [ ] `config/environment.local.yaml` set up with `./scripts/setup-environment.sh --init`
      from the hub (target repo, tracker, labels, branch pattern).
- [ ] CI workflow with `checks`, `tests` and `secrets` jobs, passing on a first PR.
- [ ] `.gitleaks.toml` (only if there are known false positives).
- [ ] `CHANGELOG.md` with an empty `## [Unreleased]` section.
- [ ] `.github/workflows/ai-review.yml` copied from the hub.
- [ ] **human:** add the `ANTHROPIC_API_KEY` or `CLAUDE_CODE_OAUTH_TOKEN` Actions secret.
- [ ] **human:** import `templates/sdlc/main-ruleset.json` with the repository's job names.
- [ ] **human:** turn on "Automatically delete head branches".
- [ ] **human:** import `templates/sdlc/tags-ruleset.json` (iOS repos using `ios-asc-release`: also add the GitHub Actions bypass).
- [ ] **human:** for a public repository, apply the public-repository settings above.
- [ ] First `sdlc-kpis` run saved as the baseline, and a `quality-audit` with findings filed.

## Changing this guide

This guide changes like any other hub file: an issue in `white-oak-ai/white-oak-ai-hub`,
then a PR through `pr-workflow`. A change that adds a rule other repositories must adopt
is called out in the CHANGELOG so their agents and owners see it.
