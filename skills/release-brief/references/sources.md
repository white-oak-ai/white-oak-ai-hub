# Where release history lives, and what marks quality work

Read this in step 1 and step 4 of the skill. Paths are common places, not guarantees:
list the repo's `docs/` and root folders first and follow what's there.

## Finding the sources

| What | Where it usually is | How to find it |
|---|---|---|
| Branch flow and channels | `AGENTS.md`, `CLAUDE.md`, `README.md`, `CONTRIBUTING.md`, `docs/` | `git grep -n -i -E 'testflight\|internal\|external\|release branch\|dev branch\|channel'` |
| iOS version | `*.xcodeproj/project.pbxproj`, `*.xcconfig`, `Info.plist` | `git grep -n -E 'MARKETING_VERSION\|CFBundleShortVersionString\|CURRENT_PROJECT_VERSION' <ref>` |
| Android version | `app/build.gradle(.kts)`, `gradle.properties`, `libs.versions.toml` | `git grep -n -E 'versionName\|versionCode' <ref>` |
| Web or Node version | `package.json` | `git show <ref>:package.json \| jq -r .version` |
| Python version | `pyproject.toml`, `setup.cfg`, `__init__.py` | `git grep -n -E '^version\|__version__' <ref>` |
| Version bumps | PRs and commits that change the lines above | `jq` on `pulls.json` for titles with `bump`, `version`, `release`; `git log -S MARKETING_VERSION --oneline` (needs history: `git fetch --depth=500`) |
| Release notes, What's New | `docs/`, `release-notes/`, `fastlane/metadata/*/release_notes.txt`, `CHANGELOG.md`, `whats-new*` | `git ls-files \| grep -i -E 'release.?notes\|whats.?new\|changelog'` |
| Store review history | review or rejection logs in `docs/`; issues titled with "App Review", "rejected", "Guideline" | `git ls-files \| grep -i -E 'review\|rejection\|submission'`; `jq` on `issues.json` |
| QA and launch docs | test plans, submission and launch checklists | `git ls-files \| grep -i -E 'qa\|test.?plan\|checklist\|launch'` |
| CI and release safety | `.github/workflows/`, `ci_scripts/`, `.forgejo/workflows/`, `fastlane/` | `git log --oneline -- .github/workflows` (with history); `gh api repos/<owner>/<repo>/rulesets` |
| Plans beyond the latest version | open milestones, roadmap docs, issues labeled `epic` or `roadmap` | `jq '.[] \| select(.state=="open")' milestones.json` |

## Store email (when a mail connector is available)

Search for the app's name with the store's sender or subject words. These only confirm
dates and outcomes; quote nothing else from them.

- App Store Connect: "App Store Connect", "status of your app", "Ready for Distribution",
  "Submission Complete", "Guideline", "rejected", "App Review"
- TestFlight: "TestFlight", "is now available to test", "build has completed processing"
- Google Play Console: "Google Play Console", "is now live", "update approved", "rejected"

If nothing turns up, the brief's gaps section says so and names where the dates came
from instead.

## Signals that a PR or issue is quality work

Use these to shortlist; open the body before citing anything.

- **Labels:** `bug`, `crash`, `regression`, `quality`, `test`, `tests`, `ci`, `a11y`,
  `accessibility`, `performance`, `security`, `privacy`, `reliability`, `data-loss`
- **Title words:** test, UI test, regression, crash, data loss, lose, corrupt, overwrite,
  sync, restore, migrate, accessibility, VoiceOver, Dynamic Type, contrast, performance,
  launch time, memory, leak, concurrency, warning, lint, CI, build, workflow, required
  check, ruleset, branch protection, review, reviewer, privacy, manifest, logging,
  diagnostics, MetricKit, crash report, feedback, feature flag, QA, checklist
- **Files touched:** test targets (`*Tests/`, `*UITests/`, `__tests__/`, `tests/`,
  `androidTest/`), workflow files, lint or compiler settings, privacy manifests

`jq` shortlist example:

```bash
jq -r '.[] | select((.labels | map(ascii_downcase) | any(test("bug|crash|test|ci|a11y|access|perf|secur|privacy|quality")))
                    or (.title | test("(?i)test|crash|data|sync|accessib|voiceover|ci|build|review|privacy|flag|qa|checklist")))
            | "\(.number)\t\(.base)\t\(.merged_at[:10])\t\(.title)"' <wf>/gh/pulls.json
```

## Turning a PR into a bullet

Say what the user or the team gets, then the reference. Compare:

- Weak: "Refactor persistence layer (#213)."
- Strong: "One bad entry in the saved file no longer wipes every saved place, and
  restoring from iCloud on a new device brings the places back (#203, #204, PR #213)."
