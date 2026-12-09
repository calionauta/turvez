#!/usr/bin/env bash
# Conventional Commits check shared by the commit-msg hook and CI.
#
# Usage:
#   scripts/commit-msg-lint.sh --file <message-file>   # git hook
#   scripts/commit-msg-lint.sh --range <rev-range>     # CI (git log subjects)
set -euo pipefail

valid='^(feat|fix|docs|style|refactor|perf|test|build|ci|chore|revert)(\([a-z0-9._/-]+\))?!?: .+'

check() {
  local subject="$1"
  case "$subject" in
    "Merge "*|"Revert "*|"fixup! "*|"squash! "*|"amend! "*|"Initial commit"*) return 0 ;;
  esac
  printf '%s\n' "$subject" | grep -Eq "$valid"
}

# hint — explain a rejection in the words of the fix, not of the rule.
#
# Why: the blocking message listed the allowed types, which answers "what is
# legal" but not "what do I type for THIS change". A local tool that writes its
# own prefix (the engram pin writes `engram: ...`) gets blocked and the author
# has to translate the rule by hand. The common shape is a prefix that is a
# TOOL, not a change kind: the tool name belongs in the scope.
hint() {
  local subject="$1"
  # `<word>:` with a word that is not an allowed type: the author most likely
  # meant a scope. Inspect the PREFIX only — a `(` or `!` in the description is
  # irrelevant, and reading the whole subject silently disabled this hint for
  # the very message that motivated it (`engram: versiona o pin (.engram/...)`).
  local prefix="${subject%%:*}"
  [ "$prefix" != "$subject" ] || return 0
  case "$prefix" in
    *"("*|*"!"*) return 0 ;;
  esac
  case "$prefix" in
    *[!a-z]*|"") return 0 ;;
  esac
  case "$prefix" in
    feat|fix|docs|style|refactor|perf|test|build|ci|chore|revert) return 0 ;;
  esac
  printf 'hint: `%s` is not a commit type. If it names a tool or area, use it as a scope: %s\n' \
    "$prefix" "chore($prefix): <what changed>" >&2
}

usage() {
  echo "usage: $0 --file <message-file> | --range <rev-range>" >&2
  exit 2
}

[ $# -eq 2 ] || usage

case "$1" in
  --file)
    subject="$(head -n 1 "$2")"
    if check "$subject"; then exit 0; fi
    hint "$subject"
    cat >&2 <<'MSG'
commit blocked: message must follow Conventional Commits.
  feat: add invoice approval
  fix(api)!: drop legacy webhook
  docs: pin ops repos to release tags

Allowed types: feat fix docs style refactor perf test build ci chore revert.
See AGENTS.md ("Commits and releases").
MSG
    exit 1
    ;;
  --range)
    failed=0
    while IFS= read -r subject; do
      if ! check "$subject"; then
        echo "invalid commit subject: $subject" >&2
        hint "$subject"
        failed=1
      fi
    done < <(git log --format=%s "$2")
    if [ "$failed" -ne 0 ]; then
      echo "Conventional Commits required (see AGENTS.md)." >&2
      exit 1
    fi
    ;;
  *) usage ;;
esac
