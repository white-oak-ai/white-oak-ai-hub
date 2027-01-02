#!/usr/bin/env bash
# Shared helpers for pr-workflow scripts. Source it; don't run it.
#
# These avoid `gh repo view` and `gh pr view`, which use GitHub GraphQL. GraphQL is
# blocked in Claude Code cloud sessions, so every lookup here uses git or REST.

# owner/repo from the origin remote, falling back to gh.
repo_slug() {
  local url slug
  url="$(git remote get-url origin 2>/dev/null || true)"
  # Last two path segments: git@host:o/r.git, https://host/o/r, http://proxy/git/o/r ...
  slug="$(sed -E 's#\.git/?$##; s#/$##; s#.*[/:]([^/:]+/[^/:]+)$#\1#' <<<"$url")"
  if [[ "$slug" =~ ^[^/]+/[^/]+$ ]]; then
    echo "$slug"
  else
    gh repo view --json nameWithOwner -q .nameWithOwner
  fi
}

# Head commit SHA of a PR, over REST.
pr_head_sha() {
  gh api "repos/$(repo_slug)/pulls/$1" --jq .head.sha
}

# A commit's checks as a JSON list of {name, result}, where result is "ok", "pending" or
# the failing conclusion. Combines check runs and commit statuses. Fails if GitHub couldn't
# be read, so callers never mistake that for "no checks".
commit_checks() {
  local repo="$1" sha="$2" runs statuses
  runs="$(gh api --paginate "repos/$repo/commits/$sha/check-runs?per_page=100" \
    --jq '.check_runs[] | {name, status, conclusion}' 2>/dev/null)" || return 1
  statuses="$(gh api --paginate "repos/$repo/commits/$sha/status?per_page=100" \
    --jq '.statuses[] | {name: .context, state}' 2>/dev/null)" || return 1
  { jq -c '{name, result: (if .status != "completed" then "pending"
                           elif (.conclusion | IN("success", "neutral", "skipped")) then "ok"
                           else "\(.conclusion)" end)}' <<<"$runs" \
      && jq -c '{name, result: (if .state == "failure" or .state == "error" then .state
                                elif .state == "pending" then "pending" else "ok" end)}' <<<"$statuses"
  } | jq -s .
}

# failed_checks / pending_checks <commit_checks JSON>: one check per line. A check without a
# name still gets a line, so callers can test for an empty list.
failed_checks() { jq -r '.[] | select(.result | IN("ok", "pending") | not) | "\(.name): \(.result)"' <<<"$1"; }
pending_checks() { jq -r '.[] | select(.result == "pending") | if (.name // "") == "" then "(unnamed check)" else .name end' <<<"$1"; }

# --- Which git host -------------------------------------------------------------------
#
# The scripts keep one interface on every host. GitHub runs the code in each script;
# GitLab, Bitbucket Cloud and Azure DevOps are handed to providers/<host>.sh.
#
# Detection, first match wins:
#   1. PR_WORKFLOW_PROVIDER (github | gitlab | bitbucket | azure)
#   2. git config pr-workflow.provider (same values; set it once per repo for a
#      self-hosted GitLab whose host name doesn't contain "gitlab")
#   3. the origin remote's host: bitbucket.org -> bitbucket; dev.azure.com,
#      ssh.dev.azure.com or *.visualstudio.com -> azure; a host containing "gitlab" ->
#      gitlab; anything else -> github, so GitHub, GitHub Enterprise and git proxies
#      work exactly as before.

# The origin remote's host name, without user, port or path.
remote_host() {
  local url
  url="$(git remote get-url origin 2>/dev/null || true)"
  if [[ "$url" == *://* ]]; then
    url="${url#*://}"; url="${url%%/*}"; url="${url##*@}"; url="${url%%:*}"
  else
    url="${url%%:*}"; url="${url##*@}"   # scp-like: user@host:path
  fi
  tr '[:upper:]' '[:lower:]' <<<"$url"
}

vcs_provider() {
  local p host
  p="${PR_WORKFLOW_PROVIDER:-$(git config --get pr-workflow.provider 2>/dev/null || true)}"
  if [[ -n "$p" ]]; then
    case "$(tr '[:upper:]' '[:lower:]' <<<"$p")" in
      github) echo github ;;
      gitlab) echo gitlab ;;
      bitbucket|bitbucket-cloud) echo bitbucket ;;
      azure|azure-devops|azuredevops|ado) echo azure ;;
      *) echo "Error: unknown provider '$p'. Use github, gitlab, bitbucket or azure." >&2; return 1 ;;
    esac
    return 0
  fi
  host="$(remote_host)"
  case "$host" in
    bitbucket.org|*.bitbucket.org) echo bitbucket ;;
    dev.azure.com|ssh.dev.azure.com|*.visualstudio.com) echo azure ;;
    *gitlab*) echo gitlab ;;
    *bitbucket*)
      echo "Error: $host looks like Bitbucket Server/Data Center, which pr-workflow doesn't support (only Bitbucket Cloud)." >&2
      return 1 ;;
    *) echo github ;;
  esac
}

# Call at the top of a script, after sourcing this file: on GitHub it returns and the
# script carries on as before; on any other host it runs the same command in
# providers/<host>.sh with the same arguments, and never returns.
route_provider() {
  local p
  p="$(vcs_provider)" || exit 1
  [[ "$p" == github ]] && return 0
  exec "$(dirname "$0")/providers/$p.sh" "$(basename "$0" .sh)" "$@"
}
