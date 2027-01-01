# White Oak AI Hub

Shared AI resources for White Oak: Claude skills, prompts, agents and MCP configs.

## Development lifecycle

[docs/SDLC.md](docs/SDLC.md) is the SDLC every White Oak AI repository follows: the hard rules for agents, which skill runs each stage, the rules each repository copies (ruleset in [templates/sdlc/](templates/sdlc/), required CI checks, AI review, versioning), the KPIs, and a starter checklist for a new repository.

## Installing skills

The hub is versioned: each release is a `vX.Y.Z` tag on `main`, listed in
[CHANGELOG.md](CHANGELOG.md) and on the
[Releases page](https://github.com/white-oak-ai/white-oak-ai-hub/releases). Repositories
that rely on these skills should pin a release rather than track `main`. See
[Pinning a version](docs/RELEASING.md#pinning-a-version-in-a-consuming-repository).

Start by cloning the repo:

```bash
git clone https://github.com/white-oak-ai/white-oak-ai-hub.git
cd white-oak-ai-hub
```

## Environment configuration (first run)

To allow skills (`issue-workflow`, `pr-workflow`, `quality-audit`, `sdlc-kpis`) to know your repositories, issue tracker (GitHub Issues, Linear, Jira, GitLab), and git conventions without asking each run, configure your environment:

```bash
./scripts/setup-environment.sh --init
```

This auto-detects your git remote and default branch, prompts for your issue tracker and project key, and writes your local configuration to `config/environment.local.yaml` (which is git-ignored).

- **Check status**: `./scripts/setup-environment.sh --check`
- **Inspect resolved configuration**: `./scripts/setup-environment.sh --json`
- **Template**: see `config/environment.example.yaml` for all options (multi-repo mappings, issue-prefix routing, branch patterns, reviewer preferences).
- **Zero secrets**: never put API keys or tokens in configuration files. Use standard CLI logins (`gh auth login`) or environment variables.

### Claude Code

Claude Code picks up skills from two places:

- `~/.claude/skills/`: available in every project (personal)
- `.claude/skills/` inside a project: available in that project only, and shared with
  anyone who clones it

**Symlink (recommended).** Running `git pull` in this repo then updates the skill too.

```bash
mkdir -p ~/.claude/skills
ln -s "$PWD/skills/pr-workflow" ~/.claude/skills/pr-workflow
```

**Copy.** Use this to pin a version or to commit the skill into a project.

```bash
git clone --depth 1 --branch v1.0.0 https://github.com/white-oak-ai/white-oak-ai-hub.git /tmp/hub
mkdir -p .claude/skills
cp -R /tmp/hub/skills/pr-workflow .claude/skills/
echo v1.0.0 > .claude/skills/pr-workflow/VERSION
```

**All skills at once:**

```bash
mkdir -p ~/.claude/skills
for s in skills/*/; do ln -sfn "$PWD/$s" ~/.claude/skills/"$(basename "$s")"; done
```

Start a new Claude Code session afterward so it loads the skills.

**Keep the links current after `git pull`.** The loop above only links the skills that
exist when you run it. To pick up new skills (and drop links to removed ones)
automatically, save this as a script outside the repo, for example
`~/.claude/sync-hub-skills.sh`, and set `HUB` to where you cloned the hub. Use the same
path your existing links use (the cleanup compares link targets as text), or re-run the
link loop from `HUB` first so they match:

```bash
#!/usr/bin/env bash
set -eu
HUB=/path/to/white-oak-ai-hub
[ -d "$HUB/skills" ] || { echo "HUB not found: $HUB" >&2; exit 1; }
mkdir -p ~/.claude/skills
# link every skill in the hub
for s in "$HUB"/skills/*/; do
  ln -sfn "${s%/}" ~/.claude/skills/"$(basename "$s")"
done
# drop links that now dangle, such as a skill removed from the hub
for l in ~/.claude/skills/*; do
  [ -L "$l" ] && [ ! -e "$l" ] || continue
  case "$(readlink "$l")" in "$HUB"/*) rm "$l" ;; esac
done
```

Make it executable (`chmod +x ~/.claude/sync-hub-skills.sh`), then add a hook for each of
`post-merge`, `post-rewrite` and `post-checkout` in `$HUB/.git/hooks/` that calls it, and
make each hook executable too:

```bash
#!/usr/bin/env bash
~/.claude/sync-hub-skills.sh
```

- `post-merge` covers a plain `git pull`, `post-rewrite` covers `git pull --rebase`, and
  `post-checkout` covers switching branches or tags. Leave out `post-checkout` if you only
  stay on `main`.
- Hooks live in `.git/hooks/`, which git doesn't track. Install them in the clone that
  `HUB` points to, and again if you reclone. If you already have one of these hooks, add
  the call to it rather than replacing it. Git ignores `.git/hooks/` if `core.hooksPath`
  is set.
- The cleanup only removes broken links that point into `$HUB`. Other entries in
  `~/.claude/skills/` are left alone.
- Start a new Claude Code session after a pull that adds skills.

### Claude apps (web, desktop, mobile)

1. Download `<skill>.zip` from the
   [latest release](https://github.com/white-oak-ai/white-oak-ai-hub/releases/latest),
   or build it yourself:
   ```bash
   ./scripts/package-skill.sh pr-workflow   # creates dist/pr-workflow.zip
   ./scripts/package-skill.sh --all         # or one zip per skill
   ```
2. In Claude, go to **Customize > Skills**, click **+**, choose **Create skill**, then
   **Upload a skill**, and pick the zip.
3. Make sure **Code execution and file creation** is turned on in Settings, since skills
   need it.

Skills you upload are private to your account until you share them. Team and
Enterprise owners can upload a skill under **Organization settings > Plugins & skills**
to give it to everyone in the organization. Skills enabled in your Claude account also
load in Claude Code when you sign in with the same account.

Upload the zip this script builds rather than zipping the folder by hand. Claude needs
the skill folder at the top of the zip (`pr-workflow.zip` → `pr-workflow/SKILL.md`), and
a zip with `SKILL.md` at its root isn't recognized as a skill.

### Skill requirements

| Skill | Needs | Best in |
|---|---|---|
| `pr-workflow` | `git`, `jq`, `curl`, `python3`, and a sign-in for your git host: `gh` signed in (`gh auth login`) for GitHub, `GITLAB_TOKEN` for GitLab, `BITBUCKET_TOKEN` (or `BITBUCKET_EMAIL` + `BITBUCKET_API_TOKEN`) for Bitbucket Cloud, `AZURE_DEVOPS_EXT_PAT` for Azure DevOps. Plus whichever reviewer you pick: nothing extra for Claude; the `codex` CLI for Codex; the `gemini` CLI for Gemini; `gh` v2.88+ and Copilot code review on your plan for Copilot (GitHub only) | Claude Code, which can reach your repo and its host |
| `issue-workflow` | `git`, `gh` signed in (`gh auth login`) with permission to label, assign and close issues, `jq`, and the `pr-workflow` skill installed alongside it (plus that skill's needs) | Claude Code, which can reach your repo and GitHub |
| `quality-audit` | `git`, `jq`. To file GitHub issues: `gh` signed in with permission to create issues and labels. For Jira, Linear, Asana, ClickUp, GitLab, Azure Boards, Notion or Trello: that tool's connector enabled in Claude. With neither, it exports `tasks.md` and an import-ready `tasks.csv` | Claude Code, which can read your repo and run its tests |
| `repo-init` | `git`, `jq`, `gh` signed in, and a checkout of this hub, which it finds by itself when symlinked | Claude Code, which can edit your repo and run its commands |
| `release-brief` | `git`, `jq`, `gh` signed in with read access to the app's repo. Optional: a mail connector, to confirm store review dates; the Claude Docs tool, to write the brief as a Claude Doc (otherwise Markdown) | Claude Code, or any Claude surface that can run the scripts and reach GitHub |
| `sdlc-kpis` | `git`, `jq`. For full data: `gh` signed in (read access to PRs, issues, deployments). Without it, falls back to local git history and covers three of the six KPIs | Claude Code, which can run the scripts and read your repo |

**Choosing the PR reviewer.** The first time you run `pr-workflow`, it asks which AI
should review your PRs: Claude Opus (recommended), Claude Sonnet, OpenAI Codex, Google
Gemini or GitHub Copilot. It saves the answer to
`~/.config/white-oak-ai-hub/pr-workflow.json` and doesn't ask again. To switch, tell
Claude something like "use Gemini to review my PRs", or run
`skills/pr-workflow/scripts/reviewer-config.sh set <claude-opus|claude-sonnet|codex|gemini|copilot>`.

**If the reviewer isn't available.** When your reviewer can't run (CLI not installed,
not signed in, timed out after 10 minutes, or returned no usable review), the skill moves
to the next reviewer on its own instead of stopping. The default order is your reviewer,
then Claude Opus, then Claude Sonnet. Each review on the PR names who reviewed it and why
any fallback happened. If nothing else can run, the skill does a single self-review,
clearly labeled, and tells you the PR still needs an independent review.

To change the fallback order:
`skills/pr-workflow/scripts/reviewer-config.sh set-fallbacks claude-sonnet,codex`.
To change the time limit for the Codex and Gemini CLIs, set `PR_REVIEW_TIMEOUT` (seconds).

**Reviewing PRs opened by hand.** `.github/workflows/ai-review.yml` has Claude review every
non-draft PR in this repo with the same senior-code-reviewer instructions and posts the
findings as a GitHub review. It skips PRs that `pr-workflow` opened or already reviewed,
never runs on fork PRs, and reads the reviewer instructions from the base branch so a PR
can't change how it is reviewed. It needs an `ANTHROPIC_API_KEY` or
`CLAUDE_CODE_OAUTH_TOKEN` Actions secret; without one it skips with a notice. To use it in
another repo, copy the workflow plus `skills/pr-workflow/agents/` and `scripts/`.

**Merging (new: on by default).** `pr-workflow` used to always leave PRs open for you;
it now merges them itself when it's safe. When the reviewer approves, every review thread is resolved (including
human comments) and CI passes, the skill merges the PR. It won't merge after a
self-review, with a comment it pushed back on still open, with failing checks or merge
conflicts, or past branch protection such as a required human approval. A repo with no
CI counts as passing, and the report says so. It only merges the exact commit the
reviewer approved: anything pushed afterward needs another review. A human's "Request
changes" review or an objection in the PR conversation also blocks it. To turn merging off and keep PRs open for
you: `skills/pr-workflow/scripts/reviewer-config.sh set-auto-merge off`.

**Picking up issues.** `issue-workflow` ranks open issues by value ÷ risk using
[`references/scoring.md`](skills/issue-workflow/references/scoring.md), and only claims
one after a readiness check passes (unblocked, clear outcome, tests run here, nothing
missing). Claiming assigns you and adds an `in-progress` label (created if missing). If
the work can't be finished, it releases the claim with a comment; if the PR is left
open, the issue stays in progress with a status comment and is closed only after the
merge. Set `ISSUE_WORKFLOW_LABEL` to use a different label and
`ISSUE_WORKFLOW_SKIP_LABELS` (comma-separated) to change which labels are never picked.
Install it next to `pr-workflow`, since it hands the PR off to that skill.

**Tracking delivery health.** `sdlc-kpis` measures six KPIs from your PR, deployment and issue
history: deployment frequency, lead time for changes, change failure rate, time to restore,
review wait time and review coverage (how many merged PRs got a human or AI review first). It writes a self-contained HTML report (plus a Markdown summary) with a
traffic-light status, trend against the previous period, the PRs and bugs driving each number
and concrete next actions. Try `skills/sdlc-kpis/scripts/run.sh --demo` to see a sample, or
copy `assets/targets.json` to `.sdlc-kpis.json` to set your own thresholds.

**Auditing quality.** `quality-audit` detects your languages, frameworks and CI, then checks for
missing or weak unit, integration, UI, end-to-end, contract, accessibility and performance
tests, and for gaps in linting, types, CI/CD, security, dependencies, observability, docs
and config. Each gap becomes a right-sized ticket with evidence and acceptance criteria,
filed in your tracker after you approve the plan. It matches the tools your project already
uses and skips tickets that already exist, so re-running it is safe. Set `QUALITY_AUDIT_LABEL`
(default `quality`) and `QUALITY_AUDIT_MAX_ISSUES` (default `25`) to change the label and the cap.
Say "audit this repo's quality and file tickets in Linear" (or Jira, GitHub, and so on).

### Subagents

`pr-workflow` works without extra setup. To also make its reviewer available as a
standalone agent in Claude Code:

```bash
mkdir -p ~/.claude/agents
ln -s "$PWD/skills/pr-workflow/agents/senior-code-reviewer.md" ~/.claude/agents/
```

## Layout

```
white-oak-ai-hub/
├── skills/
│   └── <skill-name>/
│       ├── SKILL.md        # required: frontmatter + instructions
│       ├── scripts/        # optional: executable helpers the skill calls
│       ├── references/     # optional: docs loaded only when needed
│       └── assets/         # optional: templates, images, files used in output
├── prompts/                # reusable prompts and system prompts
├── agents/                 # subagent definitions
├── mcp/                    # MCP server configs
├── docs/
│   ├── RELEASING.md        # versioning: how releases are cut
│   └── SDLC.md             # the lifecycle every White Oak AI repo follows
├── templates/
│   ├── agents-template/
│   │   ├── AGENTS.md       # copy into a repo root as the single source of truth
│   │   ├── CLAUDE.md       # imports @./AGENTS.md for Claude Code
│   │   └── .gemini/
│   │       └── settings.json # points Gemini CLI at AGENTS.md
│   ├── sdlc/
│   │   └── main-ruleset.json # default-branch ruleset to import in each repo
│   └── skill-template/
│       └── SKILL.md        # copy this to start a new skill
├── CHANGELOG.md            # what changed in each release, per skill
├── VERSION                 # current release, MAJOR.MINOR.PATCH
└── scripts/
    ├── new-skill.sh        # scaffold a new skill from the template
    ├── validate.sh         # check every SKILL.md has valid frontmatter
    ├── check-packaging.sh  # build every skill zip and check its layout
    ├── check-permissions.sh # check scripts are executable and _libs aren't
    ├── check-version.sh    # check VERSION matches a dated CHANGELOG section
    ├── release-notes.sh    # print one version's CHANGELOG section
    └── package-skill.sh    # zip a skill for upload to the Claude apps
```

## Skills

| Skill | What it does |
|---|---|
| [`repo-init`](skills/repo-init/SKILL.md) | Sets up a new or existing repository for agentic development: audits it against the SDLC starter checklist, adds only what is missing (agent instructions, hub skills, CI, secret scan, AI review, changelog, rulesets), and lists the settings only a human can change. |
| [`pr-workflow`](skills/pr-workflow/SKILL.md) | Opens a PR, has an independent senior-engineer reviewer (Claude, Codex, Gemini or Copilot, chosen once and remembered) review it, fixes the comments, re-reviews (max 3 rounds), then merges once every comment is addressed and CI passes. |
| [`quality-audit`](skills/quality-audit/SKILL.md) | Audits a codebase for missing tests (unit, integration, UI, e2e), weak tooling and config for its languages and environment, then files each gap as an evidence-backed ticket in your tracker (GitHub, Jira, Linear, Asana, ClickUp and more, or a CSV export). |
| [`feature-to-issues`](skills/feature-to-issues/SKILL.md) | Designs a feature and files implementation issues grouped under a parent issue or epic. |
| [`bug-sweep`](skills/bug-sweep/SKILL.md) | Works through every open bug one at a time, handing each to an issue-workflow subagent on a cheaper model (default Sonnet at medium effort), and backports merged fixes to release branches where the bug also exists. |
| [`resolve-parent-issue`](skills/resolve-parent-issue/SKILL.md) | Delegates a parent issue’s children to issue-workflow subagents and verifies the integrated feature before closing the parent. |
| [`issue-workflow`](skills/issue-workflow/SKILL.md) | Picks the open issue with the most value for the least risk (or the one you name), checks it's ready to work on, marks it in progress, implements and tests the fix, ships it through `pr-workflow`, then closes the issue once the PR merges. |
| [`release-brief`](skills/release-brief/SKILL.md) | Writes a plain-language brief of an app's versions from its repo history: each version's goal, what shipped and how its quality improved, backed by issue and PR numbers, with a section on what couldn't be checked. Works for any app repo. |
| [`sdlc-kpis`](skills/sdlc-kpis/SKILL.md) | Tracks six SDLC KPIs (deployment frequency, lead time, change failure rate, time to restore, review wait, review coverage) from GitHub or git history and produces an easy-to-read HTML report with trends, what is driving each number and what to do next. |

## Creating a skill

```bash
./scripts/new-skill.sh my-new-skill
```

Then edit `skills/my-new-skill/SKILL.md`.

## SKILL.md rules

- Frontmatter needs `name` and `description`.
- `name`: lowercase letters, numbers and hyphens; must match the folder name; max 64 chars.
- `description`: what the skill does **and when to use it** — this is what decides whether Claude picks it up. Max 1024 chars.
- Keep the body to at most 500 lines; `scripts/validate.sh` fails CI above that. Move long reference material into `references/` and link to it.

## Validating

```bash
./scripts/validate.sh
```

## CI

Every pull request and push to `main` runs `.github/workflows/ci.yml`. It needs no
secrets. To run the same checks locally before pushing:

```bash
./scripts/validate.sh                           # SKILL.md frontmatter
git ls-files -z '*.sh' | xargs -0 shellcheck -x # shell lint (config in .shellcheckrc)
./scripts/check-permissions.sh                  # scripts +x, _lib files not
./scripts/check-packaging.sh                    # every skill zips as <name>/SKILL.md
./scripts/check-version.sh                      # VERSION matches CHANGELOG.md
bats tests/                                     # skill script tests, fake gh (see tests/README.md)
gitleaks git --config .gitleaks.toml --log-opts="origin/main..HEAD" .  # secret scan of your commits
```

## Changing a skill or releasing

A PR that changes a skill adds a line under `## [Unreleased]` in
[CHANGELOG.md](CHANGELOG.md) that names the skill. Releases are cut by updating
`VERSION` and the CHANGELOG, merging, and pushing a `vX.Y.Z` tag, which runs
`.github/workflows/release.yml`. The full steps and the major/minor/patch rules are in
[docs/RELEASING.md](docs/RELEASING.md).

The secret scan fails the build on anything that looks like an API key or token, which
matters most in `mcp/` configs and `prompts/`. If it flags a false positive, add an
inline `gitleaks:allow` comment or put the fingerprint from the CI log in
`.gitleaksignore`; broader allowlists go in `.gitleaks.toml`. A real secret must be
rotated, not allowlisted.

If shellcheck flags something intentional, such as a jq program in single quotes,
disable that rule on the line above with a reason:
`# shellcheck disable=SC2016  # jq program, must not expand`.

## License

Apache 2.0 — see [LICENSE](LICENSE).
