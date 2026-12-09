#!/usr/bin/env bash
# test-commit-msg.sh — the commit-msg gate accepts what it should and refuses
# what it should, and the refusal teaches the fix.
#
# Why this exists: this lint runs in CI and blocks the release pipeline, but
# nothing tested it. A real commit (`engram: versiona o pin`) was rejected in CI
# and the whole release silently did not happen: no tag, no release, and no red
# signal on main, because the lint only checks the pushed range. The first
# failure was the pipeline, not a test.
#
# The cases below pin three things that were wrong or untested:
#   1. a tool name used as a TYPE is refused, and the hint says what to type
#      instead (the fix was `chore(engram): ...`)
#   2. the hint stays silent when the problem is not a scope/type mix-up —
#      a hint that fires on every rejection is noise and gets ignored
#   3. a legitimate scope is accepted: `chore(x):` and `feat(x)!:` pass, so the
#      advice the hint gives is provably valid input to the same gate
#
# Usage: ./scripts/test-commit-msg.sh
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
LINT="$HERE/commit-msg-lint.sh"
[ -x "$LINT" ] || { echo "FAIL: $LINT missing or not executable" >&2; exit 1; }

FAIL=0
MSG_FILE="$(mktemp)"
trap 'rm -f "$MSG_FILE"' EXIT

fail() { echo "FAIL: $*" >&2; FAIL=1; }

# expect_pass <subject>
expect_pass() {
  printf '%s\n' "$1" > "$MSG_FILE"
  if "$LINT" --file "$MSG_FILE" >/dev/null 2>&1; then
    return 0
  fi
  fail "expected to PASS: $1"
}

# expect_block <subject> [expected-hint-fragment]
expect_block() {
  local subject="$1" want_hint="${2:-}"
  printf '%s\n' "$subject" > "$MSG_FILE"
  local out rc hint_line
  out="$("$LINT" --file "$MSG_FILE" 2>&1)"
  rc=$?
  if [ "$rc" -eq 0 ]; then
    fail "expected to BLOCK: $subject"
    return 0
  fi
  hint_line="$(printf '%s\n' "$out" | grep '^hint:' || true)"
  if [ -n "$want_hint" ]; then
    if [ -z "$hint_line" ]; then
      fail "expected a hint for '$subject', got none"
    elif ! printf '%s' "$hint_line" | grep -qF "$want_hint"; then
      fail "hint for '$subject' does not mention '$want_hint': $hint_line"
    fi
  elif [ -n "$hint_line" ]; then
    # A hint on an unrelated rejection teaches the wrong fix.
    fail "unexpected hint for '$subject': $hint_line"
  fi
}

# 1. the real regression: a tool name as a type, and the hint that fixes it
expect_block "engram: versiona o pin de projeto (.engram/config.json)" \
             'chore(engram):'
expect_block "wmill: sobe o flow" 'chore(wmill):'

# 2. the hint must not fire when the shape is not `<word>: <what>`
expect_block "Added stuff"
expect_block "feat: "
expect_block "Feat: maiuscula"
expect_block "feat!(api): x"

# 3. the advice the hint gives is valid input; the base grammar still holds
expect_pass "chore(engram): versiona o pin de projeto"
expect_pass "feat: add invoice approval"
expect_pass "fix(api)!: drop legacy webhook"
expect_pass "docs: pin ops repos to release tags"
expect_pass "chore(main): release 0.1.17"

# 4. exempt shapes stay exempt (release-please and merge machinery rely on it)
expect_pass "Merge branch 'main' into x"
expect_pass "Revert \"feat: something\""
expect_pass "fixup! feat: something"

if [ "$FAIL" -ne 0 ]; then
  echo "test-commit-msg: FAILED" >&2
  exit 1
fi
echo "test-commit-msg: ok (4 accepted, 6 blocked, hints match)"
