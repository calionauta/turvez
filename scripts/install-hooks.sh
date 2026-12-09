#!/usr/bin/env bash
# Install repo-local git hooks (opt-in, local only, no dependencies).
#
# Git uses .githooks/ for this repo (core.hooksPath), so the hooks survive
# clones and coexist with a global core.hooksPath: each wrapper runs the
# global hook of the same name first, then the turvez check.
#
# pre-commit — recipe contract tests (template checkout only).
# commit-msg — Conventional Commits, so release-please can derive the version.
#              Merge, revert, and fixup messages are exempt.
#
# Usage: ./scripts/install-hooks.sh
set -euo pipefail

ROOT="$(git rev-parse --show-toplevel)"
HOOKS_DIR="$ROOT/.githooks"
mkdir -p "$HOOKS_DIR"

cat > "$HOOKS_DIR/pre-commit" <<'EOF'
#!/usr/bin/env bash
# turvez pre-commit: chain the global hook, then test the recipes.
set -euo pipefail
root="$(git rev-parse --show-toplevel)"
global="$(git config --global --get core.hooksPath || true)"
if [ -n "$global" ] && [ -x "$global/pre-commit" ]; then "$global/pre-commit" "$@"; fi
[ -f "$root/go.mod" ] || exit 0
cd "$root"
go test ./clients/ || { echo "commit blocked: clients contract failed"; exit 1; }
EOF

cat > "$HOOKS_DIR/commit-msg" <<'EOF'
#!/usr/bin/env bash
# turvez commit-msg: chain the global hook, then enforce Conventional Commits.
set -euo pipefail
root="$(git rev-parse --show-toplevel)"
global="$(git config --global --get core.hooksPath || true)"
if [ -n "$global" ] && [ -x "$global/commit-msg" ]; then "$global/commit-msg" "$@"; fi
lint="$root/scripts/commit-msg-lint.sh"
[ -x "$lint" ] || exit 0
exec "$lint" --file "$1"
EOF

chmod +x "$HOOKS_DIR/pre-commit" "$HOOKS_DIR/commit-msg"
git -C "$ROOT" config --local core.hooksPath .githooks

# Legacy cleanup: older versions of this script wrote the hooks into
# .git/hooks/ instead of .githooks/.
#
# Those files are not versioned and do not run while core.hooksPath points at
# .githooks — but they are not harmless. `.git/hooks/commit-msg` carried its OWN
# copy of the allowed-types pattern, so the repo had two allowlists and the one
# an editor or an agent finds first (`.git/hooks/`) was the dead one: reading it
# answers the wrong question about what will actually block a commit. Measured:
# diagnosing a rejected commit required opening the dead copy, concluding the
# hook would have blocked it, then discovering core.hooksPath pointed elsewhere.
#
# Remove only when it is ours — never delete another tool's hook.
GIT_DIR_PATH="$(git -C "$ROOT" rev-parse --git-dir)"
for h in pre-commit commit-msg; do
  LEGACY="$GIT_DIR_PATH/hooks/$h"
  if [ -f "$LEGACY" ] && grep -q "turvez $h" "$LEGACY" 2>/dev/null; then
    rm -f "$LEGACY"
    echo "removed stale legacy hook: $LEGACY"
  fi
done

echo "installed: core.hooksPath=.githooks"
echo "  pre-commit: global hook + recipe tests (template checkout only)"
echo "  commit-msg: global hook + Conventional Commits"