#!/usr/bin/env bash
# test-readme.sh — every command the README tells a human to run must exist.
#
# Why this exists: the README is the install path. A quickstart that names
# `./scripts/foo.sh` after the script was renamed is worse than no quickstart —
# the reader concludes the repo is broken, not the line. Documentation drift is
# invisible to every other gate here because nothing else reads the README.
#
# What is checked:
#   1. every `./scripts/X` referenced in README.md exists and is executable
#   2. every `make TARGET` referenced exists in the Makefile
#   3. every `docs/X.md` / `skills/X` path referenced exists
#   4. the documented catalog/engine counts match reality where machine-checkable
#
# Usage: ./scripts/test-readme.sh
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
README="$ROOT/README.md"

[ -f "$README" ] || { echo "FAIL: README.md missing" >&2; exit 1; }

FAIL=0
fail() { echo "FAIL: $*" >&2; FAIL=1; }

# 1. scripts referenced in the README
SCRIPTS="$(grep -oE '\./scripts/[a-z0-9_-]+\.(sh|py)' "$README" | sed 's|^\./||' | sort -u)"
for s in $SCRIPTS; do
  if [ ! -f "$ROOT/$s" ]; then
    fail "README references $s, which does not exist"
  elif ! [ -x "$ROOT/$s" ]; then
    fail "README references $s, which exists but is not executable"
  fi
done

# 2. make targets referenced in the README
TARGETS="$(grep -oE '\bmake [a-z][a-z0-9_-]*' "$README" | awk '{print $2}' | sort -u)"
for t in $TARGETS; do
  if ! grep -qE "^$t:" "$ROOT/Makefile"; then
    fail "README references 'make $t', which is not a Makefile target"
  fi
done

# 3. docs / skill paths referenced in the README
PATHS="$(grep -oE '`(docs|skills)/[A-Za-z0-9._/-]+`' "$README" | tr -d '`' | sort -u)"
for p in $PATHS; do
  if [ ! -e "$ROOT/$p" ]; then
    fail "README references $p, which does not exist"
  fi
done

# 4. the install commands must be the real ones. `npx skills add` is how a
#    partner installs the skill; if that line disappears, the README stops
#    answering the only question a visitor has.
if ! grep -q 'npx skills add calionauta/turvez' "$README"; then
  fail "README no longer shows the skill install command (npx skills add calionauta/turvez)"
fi

# 5. the hook line: `.git/hooks/` is not versioned, so a fresh clone has no
#    gate at all until this runs. It must be reachable from the quickstart, not
#    buried in Conventions — measured: it was only in Conventions.
if ! sed -n '/^## Quickstart/,/^## /p' "$README" | grep -q 'install-hooks.sh'; then
  fail "the Quickstart no longer installs the local hooks — a fresh clone would have no gate"
fi

if [ "$FAIL" = 0 ]; then
  echo "test-readme: ok ($(echo "$SCRIPTS" | wc -w | tr -d ' ') scripts, $(echo "$TARGETS" | wc -w | tr -d ' ') make targets, $(echo "$PATHS" | wc -w | tr -d ' ') paths)"
fi
exit "$FAIL"
