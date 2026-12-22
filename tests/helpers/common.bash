# Shared setup for the bats suite. Load it with `load helpers/common`.
# shellcheck disable=SC2034  # IW, PW and REPO are used by the .bats files that load this

HUB_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
IW="$HUB_ROOT/skills/issue-workflow/scripts"
PW="$HUB_ROOT/skills/pr-workflow/scripts"
REPO="repos/acme/widgets"

# Put the fake gh first on PATH and run each test inside a throwaway git repo whose
# origin is acme/widgets, so the scripts' repo_slug resolves without calling gh.
setup_fake_gh() {
  export GH_FIXTURES="$BATS_TEST_TMPDIR/fixtures"
  export GH_LOG="$BATS_TEST_TMPDIR/gh.log"
  mkdir -p "$GH_FIXTURES"; : >"$GH_LOG"
  export PATH="$HUB_ROOT/tests/helpers/bin:$PATH"
  unset GH_TOKEN GITHUB_TOKEN
  git init -q "$BATS_TEST_TMPDIR/work"
  cd "$BATS_TEST_TMPDIR/work" || return 1
  git remote add origin https://github.com/acme/widgets.git
  fixture GET user '{"login":"claude-bot"}'
}

_key() { local p="${2%%\?*}"; echo "${1}_${p//[^A-Za-z0-9]/_}"; }

# fixture <METHOD> <path> <json>: what the fake gh answers for that call.
fixture() { printf '%s\n' "$3" >"$GH_FIXTURES/$(_key "$1" "$2").json"; }

# fixture_full <METHOD> <path?query> <json>: like fixture, but only for that exact query string.
fixture_full() { printf '%s\n' "$3" >"$GH_FIXTURES/${1}_${2//[^A-Za-z0-9]/_}.json"; }

# fixture_error <METHOD> <path> [exit code]: that call fails.
fixture_error() { echo "${3:-1}" >"$GH_FIXTURES/$(_key "$1" "$2").exit"; }

# Every call that wasn't a read.
gh_writes() { grep -v -e '^GET ' -e '^POST graphql$' "$GH_LOG" || true; }

assert_no_writes() {
  local w; w="$(gh_writes)"
  if [[ -n "$w" ]]; then
    echo "expected no GitHub writes, got:" >&2; echo "$w" >&2; return 1
  fi
}

# assert_called <line prefix>: some logged call starts with it.
assert_called() {
  grep -qF -- "$1" "$GH_LOG" || { echo "no call matching: $1" >&2; cat "$GH_LOG" >&2; return 1; }
}

assert_not_called() {
  if grep -qF -- "$1" "$GH_LOG"; then echo "unexpected call: $1" >&2; cat "$GH_LOG" >&2; return 1; fi
}

# --- Other git hosts (fake curl) ----------------------------------------------------------

# use_remote <url>: point the test repo's origin somewhere else (GitLab, Bitbucket, ...).
use_remote() { git remote set-url origin "$1"; }

# cfixture <METHOD> <path> <json> [http-code]: what the fake curl answers for that call.
# <path> is the URL path without scheme, host or query, e.g. api/v4/projects/a%2Fb.
cfixture() {
  local p="$2"
  printf '%s\n' "$3" >"$GH_FIXTURES/curl_${1}_${p//[^A-Za-z0-9]/_}.json"
  [[ -n "${4:-}" ]] && echo "$4" >"$GH_FIXTURES/curl_${1}_${p//[^A-Za-z0-9]/_}.code"
  return 0
}

# Every call the fake curl logged that wasn't a GET, and every gh write.
curl_writes() { grep -v -e '^GET ' -e '^POST graphql$' "$GH_LOG" || true; }

# The JSON bodies sent so far, one per line.
sent_bodies() { cat "$GH_LOG.bodies" 2>/dev/null || true; }
