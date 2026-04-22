#!/usr/bin/env bash
# Upload one or more files to a GitLab project's /uploads endpoint and print
# the returned markdown embed string for each (one per line, in argument order).
#
# Exists because `glab api` has no multipart encoder — POST /projects/:id/uploads
# requires multipart/form-data. See SKILL.md § "Attaching Files" for rationale.
#
# Usage:
#   glab-upload-file.sh <file> [file...]
#
# Env:
#   GITLAB_TOKEN    (required) personal access token with api scope
#   GITLAB_PROJECT  (optional) namespace/path — overrides git-remote auto-detection
#   GITLAB_HOST     (optional) base URL, defaults to https://gitlab.com

set -euo pipefail

die() { echo "glab-upload-file: $*" >&2; exit "${2:-1}"; }

if [[ -z "${GITLAB_TOKEN:-}" ]]; then
  die "GITLAB_TOKEN env var is required (personal access token, api scope)" 2
fi

if [[ $# -eq 0 ]]; then
  die "usage: glab-upload-file.sh <file> [file...]" 2
fi

command -v curl >/dev/null 2>&1 || die "curl not found in PATH" 1
command -v jq   >/dev/null 2>&1 || die "jq not found in PATH" 1

resolve_project() {
  if [[ -n "${GITLAB_PROJECT:-}" ]]; then
    printf '%s' "${GITLAB_PROJECT//\//%2F}"
    return
  fi

  local url path
  url=$(git remote get-url origin 2>/dev/null || true)
  [[ -n "$url" ]] || die "could not detect GitLab project — run inside a git repo or set GITLAB_PROJECT=<namespace/path>" 3

  # Strip transport prefix:
  #   git@gitlab.com:ns/repo.git       -> ns/repo.git
  #   https://gitlab.com/ns/repo.git   -> ns/repo.git
  #   ssh://git@gitlab.com/ns/repo.git -> ns/repo.git
  if [[ "$url" == git@*:* ]]; then
    path="${url#*:}"
  elif [[ "$url" == *://*/* ]]; then
    path="${url#*://}"
    path="${path#*/}"
  else
    die "unrecognized remote URL format: $url" 3
  fi
  path="${path%.git}"
  [[ -n "$path" ]] || die "could not extract project path from remote: $url" 3

  printf '%s' "${path//\//%2F}"
}

PROJECT_ENC=$(resolve_project)
HOST="${GITLAB_HOST:-https://gitlab.com}"
ENDPOINT="${HOST%/}/api/v4/projects/${PROJECT_ENC}/uploads"

fail=0
for file in "$@"; do
  if [[ ! -f "$file" ]]; then
    echo "glab-upload-file: not a file: $file" >&2
    fail=1
    continue
  fi

  response=$(curl -sS --fail-with-body \
    -H "PRIVATE-TOKEN: $GITLAB_TOKEN" \
    -F "file=@${file}" \
    "$ENDPOINT" 2>&1) || {
      echo "glab-upload-file: upload failed for $file: $response" >&2
      fail=1
      continue
    }

  md=$(printf '%s' "$response" | jq -r '.markdown // empty')
  if [[ -z "$md" ]]; then
    echo "glab-upload-file: unexpected response for $file: $response" >&2
    fail=1
    continue
  fi
  printf '%s\n' "$md"
done

exit "$fail"
