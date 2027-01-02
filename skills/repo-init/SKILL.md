---
name: repo-init
description: Set up a new or existing GitHub repository for agentic AI development, following the White Oak AI SDLC starter checklist. Audits what the repo already has, adds only what is missing (AGENTS.md, CLAUDE.md, hub skills, CI, secret scan, AI review, changelog, rulesets) without overwriting anything, fills in the project facts, ships it as a PR, and lists the settings only a human can change. Use when asked to initialize, bootstrap, onboard or set up a repo for Claude or AI agents, "make this repo agent-ready", adopt the SDLC in a repo, or check whether a repo is set up correctly.
---

# Repo Init

Takes a repository from wherever it is to ready for agentic development. The script does
the mechanical part, so every repository gets the same files. You do the part that needs
judgment: the project facts, the CI commands, and merging with what is already there.

`<skill-dir>` below means this skill's folder. `<script>` means
`<skill-dir>/scripts/repo-init.sh`.

**Only asked whether a repo is set up?** Run `<script> check --repo <repo>`, report the
result, and stop. It writes nothing.

## 0. Check prerequisites

- The target is a git repository on GitHub, and `git status` is clean. If there are
  uncommitted changes, stop and ask.
- `git`, `jq` and `gh` are available. Use `gh api` (REST), never `gh pr`, `gh issue` or
  `gh repo view`: those use GraphQL, which is blocked in Claude Code cloud sessions.
- The script reads templates and skills from a checkout of the hub. It finds the hub by
  itself when this skill runs from there or is symlinked to it. Otherwise clone
  `https://github.com/white-oak-ai/white-oak-ai-hub.git` to a temporary folder, at a
  release tag if there is one, and pass `--hub <dir>` to every command.
- Read `docs/SDLC.md` in the hub. Its hard rules apply to this work too.

**Brand-new repository with no commits:** a PR needs a branch to merge into. Ask the user
to approve one first commit on the default branch containing only a `README.md`, and do
everything else through the PR.

## 1. Audit

```bash
<script> check --repo <repo>
<hub>/skills/quality-audit/scripts/detect-stack.sh <repo>
```

Read the README, the manifests, the existing workflows and any existing agent files
(`CLAUDE.md`, `GEMINI.md`, `.cursorrules`, `.github/copilot-instructions.md`).

Then **check what the repository publishes.** Some sites deploy the repository root, for
example `directory = "."` in `wrangler.toml`, `publish = "."` in `netlify.toml`, or GitHub
Pages from `/`. There, every file this skill adds could become a public page. Note the
ignore mechanism, such as `.assetsignore`, for step 3.

## 2. Open the issue and branch

Find or create one issue in the target repository for the setup, listing what the audit
found missing. Claim it, then branch from the up-to-date default branch as
`chore/<issue>-repo-init`, unless the session tells you which branch to use.

## 3. Apply and fill in

```bash
<script> apply --repo <repo>
```

It creates what is missing and prints what is left. It never changes a file that exists,
except to append to `.gitignore`. Check the default branch it prints. Then work through
each `edit` line:

- **`AGENTS.md`:** replace every template line with facts you confirmed in the code. Run
  each build, test and lint command before you write it down. Delete a section that
  doesn't apply. Invariants and privacy promises are easy to get wrong: include only ones
  the code or docs support, and ask the user about the rest, one question at a time.
- **An existing `CLAUDE.md`** or other agent file: move its content into `AGENTS.md`
  without losing any rule, then leave `@./AGENTS.md` in `CLAUDE.md`. Anything that only
  applies to Claude can stay below that line.
- **CI:** read `<skill-dir>/references/ci.md` and replace the `repo-init:todo` steps. If
  the repository already had a pull request workflow, the script added none and asks you to
  confirm that it builds and tests the project. If it does, extend it only where it has
  gaps. If it doesn't (a labeler, for example), run `<script> apply --add-ci`.
- **Committed env files:** if `check` lists any, confirm they hold no secrets. If one does,
  stop and tell the user: the secret has to be replaced, not just removed from git.
- **Published repositories:** add these to the ignore mechanism from step 1:
  - the added files: `AGENTS.md`, `CLAUDE.md`, `CHANGELOG.md`, `.claude`, `.gemini`,
    `.github` and `.gitignore`
  - local secrets and state, which a deploy from someone's computer would upload even
    though git ignores them: `.env*`, `.dev.vars*`, `environment.local.yaml`, and tool
    folders such as `.wrangler`

  Then serve the site locally and request each one. For files that don't exist, create a
  dummy first, never overwrite a real one, and delete the dummies afterwards. Each must
  return a 404 or the site's fallback page, never the file's content.

Never make a job pass without checking anything. If the project has no tests, remove the
`tests` job and report the gap.

## 4. Write the rulesets

Once the CI jobs are final, name the ones every PR must pass:

```bash
<script> rulesets --repo <repo> --checks checks,tests,secrets
```

It refuses a name that no pull request job reports, because requiring one would block
every merge. That includes matrix and reusable-workflow jobs, which report under other
names; `references/ci.md` has the fix. Rerun it with `--force` if the jobs change.

## 5. Verify and ship

1. `<script> check --repo <repo>` exits 0.
2. The commands in `AGENTS.md` and CI pass locally.
3. Read the full diff: no placeholders, no secrets, and no changes to existing files
   beyond the ones you meant to make.
4. Open the PR with the `pr-workflow` skill, with `Closes #<issue>` in the body. Confirm
   that each required job ran on the PR and passed.

## 6. Hand over what only a human can do

Don't attempt these yourself. Leave out any that are already done (read-only `gh api`
calls such as `repos/<owner>/<repo>` and `repos/<owner>/<repo>/rulesets` show most of
them), and give the rest in this order, with links to the repository's settings pages:

1. Merge the PR, if it is still open.
2. Add an `ANTHROPIC_API_KEY` or `CLAUDE_CODE_OAUTH_TOKEN` Actions secret. Until then, AI
   review skips with a notice.
3. Import `.github/rulesets/main.json` and `tags.json` under **Settings > Rules >
   Rulesets > New ruleset > Import a ruleset**. Do this after the merge: open PRs from
   before it don't have the required jobs.
   If CI creates release tags (iOS), the tag ruleset also needs the GitHub Actions bypass
   described in the SDLC guide.
4. Turn on **Automatically delete head branches**.
5. On each computer that runs the skills, only if the repository doesn't use GitHub Issues
   and the default labels and branch names: run
   `.claude/skills/<skill>/scripts/setup-environment.sh --init` for each installed skill.
   It writes a git-ignored file, so it can't be part of the PR.
6. Public repository only: the public-repository settings in the SDLC guide.

## 7. Report back

- What was already in place, what you added, and what you merged into existing files
- Anything in `AGENTS.md` that you inferred and the user should confirm
- Gaps left open, such as missing tests
- The PR link and its state, then the step 6 list
- Next steps to offer: `quality-audit` to file the gaps as issues, and `sdlc-kpis` for a
  baseline
