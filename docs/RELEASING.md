# Versioning and releasing the skills

Other repositories run these skills against their own code: `pr-workflow` merges
PRs, `issue-workflow` claims and closes issues, `ios-asc-release` ships apps. A change
here changes what happens there. This page sets out how the hub is versioned so a
consuming repository can pin a known version and upgrade on purpose.

## One version for the whole repository

The hub has a single version, `vMAJOR.MINOR.PATCH`, tagged on `main`. Every skill
in a release shares it.

Per-skill versions were considered and left out for now:

- The skills depend on each other. `issue-workflow` hands off to `pr-workflow`, and
  `bug-sweep` and `resolve-parent-issue` drive `issue-workflow`. One version means a
  pinned set always works together.
- Most changes so far touch one skill, but several (#22, #36) touched many at once.
- One tag and one CHANGELOG are easy to keep up with for a small team.

Each CHANGELOG entry names its skill, so you can tell whether a release affects the
skills you use. If the hub grows to many skills with separate owners, we can move to
per-skill tags such as `pr-workflow/v2.1.0` later without breaking existing pins.

## What counts as major, minor and patch

A skill's interface is what a consuming repository sees: the skill's name, what it
does to the repository and its tracker, its configuration keys and environment
variables, its script arguments, and the tools it needs installed.

| Bump | When | Examples |
|---|---|---|
| **Major** | A consumer has to change something, or the skill now does something to their repository that it didn't before without being asked. | Removing or renaming a skill; renaming a config key or env var; a new required CLI; turning on a new default that acts on the repository (such as auto-merge in #3); changing labels, branch names or tag formats the skill writes. |
| **Minor** | New capability that is off by default or purely additive. | A new skill; a new optional setting; support for another tracker or CI host; a new reviewer option. |
| **Patch** | Fixes and wording that don't change outcomes. | A script bug fix; clearer instructions that produce the same behavior; shellcheck fixes; docs. |

When in doubt between two levels, pick the higher one.

`example-skill`, `templates/`, `scripts/new-skill.sh` and the CI checks are part of
the repository, not the skill interface, so changes to them are patch at most.

## Day to day: every PR updates the CHANGELOG

Each PR that changes a skill adds a line under `## [Unreleased]` in
[CHANGELOG.md](../CHANGELOG.md), in the right section (Added, Changed, Deprecated,
Removed, Fixed, Security). Start the line with the skill name and end it with the
issue or PR number. Mark anything that needs consumer action with **Breaking**.

PRs that only touch CI, templates or docs about the hub itself can skip the entry.

## Cutting a release

1. Open an issue "Release vX.Y.Z" (per AGENTS.md) and a PR from `release/vX.Y.Z` that:
   - renames `## [Unreleased]` to `## [X.Y.Z] - YYYY-MM-DD` and adds a fresh empty
     `## [Unreleased]` above it;
   - updates the compare links at the bottom of the CHANGELOG;
   - writes `X.Y.Z` to the root `VERSION` file.
2. Pick the bump from the highest-level entry in the section: any **Breaking** entry
   means major, any Added means at least minor, otherwise patch.
3. Merge the PR through `pr-workflow` as usual.
4. Tag the merge commit on `main` with an annotated tag and push it:
   `git tag -a vX.Y.Z -m "vX.Y.Z" && git push origin vX.Y.Z`.
5. The release workflow (`.github/workflows/release.yml`) runs on the tag. It checks
   the tag matches `VERSION` and has a dated CHANGELOG section
   (`scripts/check-version.sh`), builds one `<skill>.zip` per skill with a `VERSION`
   file inside the skill folder, and creates a GitHub Release whose notes are that
   version's CHANGELOG section (`scripts/release-notes.sh`).

CI runs `scripts/check-version.sh` on every PR, so `VERSION` and the CHANGELOG
can't drift apart. Zips keep the plain `<skill>.zip` name because the Claude apps
expect `<skill>.zip` → `<skill>/SKILL.md`; the release tag in the download URL
carries the version.

Tags are never moved or deleted once pushed. A bad release is fixed with a new
patch release.

## Pinning a version in a consuming repository

Pick whichever matches how the repository installs skills today.

**Copy into the project (recommended for shared repositories).** The skill is
committed to the project, so everyone and every CI run gets the same version.

```bash
git clone --depth 1 --branch v1.0.0 https://github.com/white-oak-ai/white-oak-ai-hub.git /tmp/hub
mkdir -p .claude/skills
cp -R /tmp/hub/skills/pr-workflow .claude/skills/
echo v1.0.0 > .claude/skills/pr-workflow/VERSION
```

To upgrade, read the CHANGELOG between your version and the new one, then repeat
with the new tag.

**Git submodule.** Keeps the whole hub at one pinned commit inside the project.

```bash
git submodule add https://github.com/white-oak-ai/white-oak-ai-hub.git .claude/white-oak-ai-hub
git -C .claude/white-oak-ai-hub checkout v1.0.0
ln -s ../white-oak-ai-hub/skills/pr-workflow .claude/skills/pr-workflow
git add .gitmodules .claude
```

**Personal symlinks.** For your own machine. Check out a tag instead of tracking
`main`:

```bash
git -C /path/to/white-oak-ai-hub fetch --tags
git -C /path/to/white-oak-ai-hub checkout v1.0.0
```

Tracking `main` still works if you want every change as it lands.

**Claude apps (web, desktop, mobile).** Download `<skill>.zip` from the
GitHub Release for that version and upload it under **Customize > Skills**.

## Finding the version you have

- A copied or uploaded skill has a `VERSION` file in its folder.
- A clone or submodule: `git describe --tags`.
