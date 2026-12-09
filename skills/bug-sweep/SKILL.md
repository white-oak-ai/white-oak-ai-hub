---
name: bug-sweep
description: Fix every open bug in a repository by handing each to an issue-workflow subagent, one at a time by default, then optionally backport each merged fix to release branches where the bug also exists. Workers run on a configurable cheaper model (default Sonnet at medium effort). Use when asked to fix all the bugs, clear the bug backlog, work through the open bug issues, or fix bugs and also get them into the release branch.
---

# Bug sweep

Act as coordinator. You don't fix bugs yourself; you pick them, hand each one to a
worker subagent running the `issue-workflow` skill, check what came back, and decide
the next step. Each worker starts cold, so give it a self-contained assignment.

`<skill-dir>` below means this skill's folder.

## 0. Check prerequisites & settings

- Read the environment configuration (`config/environment.local.yaml`, or
  `<skill-dir>/references/environment.md`). Run `./scripts/setup-environment.sh --init`
  from the hub if it's missing. The repo's own instructions (AGENTS.md, CLAUDE.md) win
  over these defaults: branch names, which branch PRs target, labels, build commands.
- `issue-workflow` and `pr-workflow` must be available (skills list, or
  `<skill-dir>/../issue-workflow/SKILL.md`). Workers need them too; if they lack your
  skill catalog, put the skill file paths in their assignment.
- `gh auth status` succeeds and `git status` is clean in the checkout workers will use.

Settings, from `bug_sweep` in the environment config, overridden by what the user asks:

| Setting | Default | Meaning |
|---|---|---|
| `label` | `bug` | Issues to sweep. |
| `order` | priority label high → low, then oldest first | Pick order. |
| `worker_model` | `sonnet` | Model for fix and backport workers. |
| `worker_effort` | `medium` | Reasoning effort for workers. |
| `concurrency` | `1` | Workers at once. Above 1 needs isolated worktrees. |
| `release_branches` | none | Branches to backport to, each with an optional `version_file` (where its version lives). |
| `backport` | `ask` | `always`, `ask` (default) or `never`. |

**Never assume a release branch's version.** Branches move: the owner pushes a new
version to the release branch, so the version you saw last week or in config may be
stale. Read it from the branch itself each sweep, before the first backport (step 5).
A `version` in config is only a fallback when the branch has no version file.

Cheaper workers are the default because a sweep runs many full fix cycles; one cycle on
the strongest model can use a large share of a usage window. Use a stronger model for a
single issue the user marks as hard, or after a cheap worker fails on it once.

## 1. Build the list

List open issues with the label, newest data first:

```bash
gh api "repos/<owner>/<repo>/issues?labels=<label>&state=open&per_page=100" \
  --jq '.[] | select(.pull_request | not) | [.number, .title, ([.labels[].name] | join(","))] | @tsv'
```

Then take out:
- issues with the in-progress label, an assignee other than you, or an open PR
  (search `gh api "search/issues?q=repo:<owner>/<repo>+is:pr+is:open+<n>"`): someone else
  owns them. If the open PR is from an earlier sweep that stopped partway, keep the issue
  and mark it **resume** (step 4).
- issues with a skip label (`ticketing.workflow_states.skip_labels`).

Sort by `order` and show the user the list (number, title, priority, resume or new) in a
short message. Carry on without waiting; the user can interrupt.

## 2. Dispatch fix workers

With `concurrency: 1`, run one worker at a time in the shared checkout: wait for its
result before starting the next. With more, give each worker an isolated worktree on its
own branch from the latest default branch, and serialize issues that touch the same files.

Start each worker with the model and effort settings (for the Agent tool: `model` and
`effort`; in a Workflow script: `agent(prompt, {model, effort})`). Assignment:

> Resolve [issue URL] using the issue-workflow skill in named-issue mode. Work only on
> this issue, on a branch from the latest [default/working branch], with PRs against
> [that branch]. Follow it through readiness, claim, implementation, local build and
> tests, pr-workflow (review, fixes, CI) and closeout. Fix every item in the issue; for an
> item that isn't a real bug or is too risky here, say why in the PR and file a follow-up
> issue rather than dropping it. If the issue is blocked or not ready, return the reason
> without picking another issue. When done, check whether the same bug exists on
> [release branches] by reading the same code there (`git show <branch>:<path>`). Return:
> issue and PR links, merged or not, merge commit, the fix's non-merge commit SHAs, how
> the build was verified, whether the bug exists on each release branch and why, what
> still needs a manual or device check, and anything left undone.

## 3. Check each result

Before the next dispatch, confirm it yourself rather than trusting the report:
the PR's state and merge commit, the issue closed with the in-progress label gone, and
the target branch containing the merge.

- **Merged:** go to step 5 for backports, then the next issue.
- **PR open, waiting on CI or review:** if the worker stopped only because it ran out of
  time while CI was pending, check the CI result yourself; if it passed and nothing else
  holds the PR, merge it under the repo's rules, then close out the issue as
  issue-workflow step 7 does. Otherwise record what it waits on and move on.
- **Blocked or not ready:** record the reason and move on. Don't retry it in this sweep.
- **Worker died** (usage limit, crash): stop dispatching. See step 6.

## 4. Resume, don't restart

An issue from an earlier, interrupted sweep has a branch, maybe an open PR, and the
in-progress label from that run. Give its worker a resume assignment: the branch and PR,
the last pushed commit, what CI and reviewers last said, and "continue this work; don't
start over or open a second PR". The in-progress label from your own earlier run is
yours.

## 5. Backport to release branches

Backports always cherry-pick the merged commits (`git cherry-pick -x`); a worker never
rewrites the fix by hand on the release branch. A hand-written port can drift from what
was reviewed, and loses the link back to the original commit.

First read each release branch's current version from the branch, not from config or
memory:

```bash
git fetch origin <branch>
git show origin/<branch>:<version_file>   # then pick out the version
```

Use `version_file` from config if set. Otherwise look for the usual places: `project.yml`
or `*.xcodeproj/project.pbxproj` (`MARKETING_VERSION`), `package.json` (`"version"`),
`pyproject.toml`, `Cargo.toml`, `build.gradle(.kts)` (`versionName`), `pubspec.yaml`,
`VERSION`, or the latest tag reachable from the branch (`git describe --tags --abbrev=0
origin/<branch>`). Also read the working branch's version, so you can tell which
features are newer than the release. If you can't find a version, say so and name the
branch alone; don't guess one. Call the result `<version>` below, and show it to the
user with the backport plan.

For each merged fix and each release branch where the worker said the bug exists:
skip if `backport: never`; with `ask`, ask the user once per sweep or per issue, as
they prefer. Then start a backport worker (same model and effort):

> Backport the fix for [issue URL] to [release branch], which is version [version you
> just read from it] (re-read it from [version file] and stop if it differs). The fix is merged as
> [PR URL], commits [SHAs]. First confirm the bug exists on [release branch]; if not,
> stop and say why. Branch from it and cherry-pick those commits with `git cherry-pick -x`
> (the squash commit if it was squash-merged; never a merge commit). Never re-implement
> the fix by hand: the release branch must get the change that was reviewed and tested.
> Resolve conflicts by adapting the picked change to that branch's code; if it needs code
> the branch doesn't have, stop and say what. Don't bring along features, strings or files
> that only exist on the newer branch, and don't change its version number. Build and
> test locally. Open a PR against [release branch] titled "[original title]
> ([version])" that links the original PR, says what was adapted and how it was
> verified, and doesn't use "Closes" (the issue is already closed). Run pr-workflow for
> review if you adapted more than trivial conflicts. Merge it under the repo's rules for
> that branch. Return the PR link, merged or not, merge commit and verification.

Make sure the backport didn't change the working branch.

## 6. Stopping partway

Stop dispatching when a worker dies on a usage limit, when the user asks to pause, or
after two workers in a row fail for the same reason. Before handing back:
- For each issue in flight, leave it truthful: an open PR keeps its claim with a status
  comment; no PR means release the claim (issue-workflow's `release-issue.sh`).
- Tell the user where it stopped and how to resume: the issues done, the one in flight
  with its branch and PR, and the ones not started. If you ran the sweep as a Workflow
  script, keep finished calls unchanged so a resume reuses their results, and change the
  in-flight issue's call to a resume assignment.

To pause at a clean point, finish the current issue (and its backport, if approved) and
stop before dispatching the next.

## 7. Report back

- each issue: PR link, merged or open (and what it waits on), how it was verified
- each backport: PR link and state, or why it wasn't needed
- issues skipped and why (claimed, blocked, not ready)
- follow-up issues workers filed
- what still needs a manual or device check
- if stopped early: where, why, and how to resume
