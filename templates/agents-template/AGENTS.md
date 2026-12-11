# <Project Name>

<One-sentence summary of what this project is, its stack/platform, and where the main docs live (e.g. `README.md`).>

## Branches and releases

- **`dev`** (or `main`) is the working branch. Branch from it and open pull requests against it.
- **`main`** is for production / external releases. Do not push or open pull requests to `main` unless asked.
- <Note any branch-name triggers, CI/CD pipelines, or auto-merge rules.>

## Architecture & code map

<Brief map of top-level directories, build targets, or services so an agent knows where things live without scanning the whole repo.>

- **`<dir-or-target>/`** — <responsibility>
- **`<tests-dir>/`** — <unit / integration / UI test layout>

## Key decisions & invariants

<Rules that hold across files and are easy to break if an agent doesn't know them.>

- **<Invariant 1>:** <e.g. single writer for state, schema backwards-compatibility, cost/rate limits, API key fallbacks>
- **<Invariant 2>:** <e.g. identifiers/config that must stay in sync across files>

## Privacy & security promises

<What user data stays on-device vs. leaves the device, secrets handling, and any user-facing commitments that must not be broken without explicit approval.>

- Never commit secrets, API keys, or credentials.
- <Data/network boundaries or opt-in requirements.>

## Code style

- Match the surrounding codebase's patterns, naming, and concurrency/error-handling conventions.
- Keep builds warning-free and avoid adding new third-party dependencies unless discussed.
- Write comments to explain *why* (not *what*).
- Update `README.md` (and any relevant docs) in the same PR when behavior changes.

## Building and testing

- **Build:** `<build command>`
- **Test:** `<test command>`
- **Lint / format:** `<lint command>`

<Note how to run targeted tests, what runs in CI, and whether tests must stay offline.>

## Development lifecycle

This repository follows the [White Oak AI SDLC](https://github.com/white-oak-ai/white-oak-ai-hub/blob/main/docs/SDLC.md). Read it before starting work. Its hard rules apply here; where this file is stricter, follow this file.

## Project management

Tasks live in `<issue tracker / org/repo>`.

1. Find or create an issue before starting work.
2. Mark the issue `in progress` so parallel sessions do not collide.
3. Reference the issue (e.g. `Closes #<n>`) in the PR description.
4. File newly discovered bugs or follow-ups as separate issues rather than expanding scope.
