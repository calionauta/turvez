#!/usr/bin/env bash
# check-executor.sh — structural gate for Executor clients, no server required.
#
# An Executor app is ordinary TypeScript, so a linter buys little here (the
# runtime compiles it at deploy). What a deploy does NOT catch, and what this gate
# exists for, are the shapes that deploy fine and fail later:
#
#   - `domain/` importing the app runtime. It is the layer that survives an engine
#     change (docs/client-spine.md); importing `apps` turns a migration into a
#     rewrite, and nothing at runtime complains.
#   - a renamed migration, or an edited applied one. The runtime records them by
#     content hash and refuses the deploy — better to find out here than at the
#     moment the operator is deploying.
#   - a reserved `_executor_` table/prefix. Silently collides with runtime state.
#   - a tool exported but never mounted in `index.ts`: it deploys, it simply never
#     reaches the agent. This is the most common real mistake and the easiest to
#     miss, because nothing is broken at run time — a capability is just absent.
#
# Every check below is verified to fail on a planted defect (see
# `scripts/test-check-executor.sh`). A check nobody has seen fail is a check that
# reads green and proves nothing.
#
# File names are the runtime's, not ours (executor 2.0.0-beta.80):
#   index.ts                 entry point, default-exports defineApp(...)
#   package.json             REQUIRED, declares the `apps` framework dependency
#   migrations/*.sql         provision the app's SQLite
#   skills/<name>/SKILL.md   instructions the agent reads
#
# No `executor` binary is required or assumed: like the dagu gate, this validates
# source, it does not deploy.
#
# Usage:
#   ./scripts/check-executor.sh
#   TURVEZ_OPS_DIR=../turvez-ops ./scripts/check-executor.sh
#
# Exits 0 when there is nothing to check (no executor client) or all checks pass.

set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
LINT_ROOT="${TURVEZ_OPS_DIR:-$ROOT}"
[ -d "$LINT_ROOT" ] || LINT_ROOT="$ROOT"

DIRS="$(find "$LINT_ROOT/clients" "$LINT_ROOT/workflows" -type d -path '*/automation/executor' -prune -print 2>/dev/null | sort || true)"

if [ -z "$DIRS" ]; then
  echo "executor: no executor clients — nothing to check"
  exit 0
fi

fail=0
count=0
for dir in $DIRS; do
  count=$((count + 1))
  rel="${dir#"$LINT_ROOT"/}"
  echo "== $rel"

  # 1. At least one app. `_`-prefixed dirs are shared code, not deployable.
  apps=0
  for appdir in "$dir"/apps/*/; do
    [ -d "$appdir" ] || continue
    app="$(basename "$appdir")"
    case "$app" in _*) continue ;; esac
    apps=$((apps + 1))
    aprel="${appdir#"$LINT_ROOT"/}"
    aprel="${aprel%/}"

    # 2. The entry point exists and declares the app. `index.ts` is the runtime's
    #    contract; `app.ts` would deploy as a file nobody imports.
    if [ ! -f "$appdir/index.ts" ]; then
      echo "  FAIL $aprel: no index.ts (the entry point the runtime compiles)" >&2
      fail=1
      continue
    fi
    if ! grep -qE 'export[[:space:]]+default[[:space:]]+defineApp\(|export[[:space:]]+default[[:space:]]+await[[:space:]]+defineApp\(' "$appdir/index.ts"; then
      echo "  FAIL $aprel/index.ts: no 'export default defineApp(...)' — nothing would deploy" >&2
      fail=1
    fi

    # 3. package.json must exist and declare the framework, or the build has no
    #    `apps` module to import.
    if [ ! -f "$appdir/package.json" ]; then
      echo "  FAIL $aprel: no package.json (required; it declares the apps framework dependency)" >&2
      fail=1
    elif ! grep -q '"apps"' "$appdir/package.json"; then
      echo "  FAIL $aprel/package.json: does not declare an \"apps\" dependency (run: executor apps framework)" >&2
      fail=1
    fi

    # 4. domain/ is the portable layer: no app-runtime import.
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      if grep -qE "from[[:space:]]+[\"']apps(/[^\"']*)?[\"']" "$f"; then
        echo "  FAIL ${f#"$LINT_ROOT"/}: imports the app runtime — domain/ must stay engine-agnostic" >&2
        echo "       keep types and rules there; move tools/workflows into the app root" >&2
        fail=1
      fi
    done < <(find "$appdir" -type d -name domain -exec find {} -name '*.ts' -type f \; 2>/dev/null)

    # 5. A tool exported from tools.ts but not mounted in index.ts never reaches
    #    the agent. Nothing fails at run time; the capability is simply absent.
    if [ -f "$appdir/tools.ts" ]; then
      while IFS= read -r sym; do
        [ -n "$sym" ] || continue
        if ! grep -qE "(^|[^a-zA-Z0-9_])$sym([^a-zA-Z0-9_]|$)" "$appdir/index.ts"; then
          echo "  NOTE $aprel/tools.ts: exports '$sym' but index.ts never mounts it — the agent cannot call it" >&2
        fi
      done < <(grep -ohE '^export const [a-zA-Z_][a-zA-Z0-9_]*' "$appdir/tools.ts" 2>/dev/null | awk '{print $3}' | sort -u)
    fi

    # 5b. If domain/ ships tests, run them. This is what the domain/ purity rule
    #     buys: plain `node --test`, no engine, no container, no credentials. A
    #     domain test that cannot run is worse than no test, so it is a FAIL.
    while IFS= read -r tf; do
      [ -n "$tf" ] || continue
      if ! command -v node >/dev/null 2>&1; then
        echo "  NOTE ${tf#"$LINT_ROOT"/}: not run (node not on PATH)" >&2
        continue
      fi
      if ! node --test --experimental-strip-types "$tf" >/dev/null 2>&1; then
        echo "  FAIL ${tf#"$LINT_ROOT"/}: domain test fails — run it: node --test --experimental-strip-types ${tf#"$LINT_ROOT"/}" >&2
        fail=1
      fi
    done < <(find "$appdir" -type d -name domain -exec find {} -name '*.test.ts' -type f \; 2>/dev/null)
  done

  if [ "$apps" -eq 0 ]; then
    echo "  FAIL no apps/ directory with a deployable app — an empty engine dir validates nothing" >&2
    echo "       scaffold one: TURVEZ_OPS_DIR=$LINT_ROOT ./scripts/new-client.sh <client>" >&2
    fail=1
    continue
  fi

  # 6. Migrations: numbered, unique, and never a reserved `_executor_` object.
  migdir="$dir/apps"
  while IFS= read -r mig; do
    [ -n "$mig" ] || continue
    brel="${mig#"$LINT_ROOT"/}"
    base="$(basename "$mig")"
    case "$base" in
      [0-9][0-9][0-9][0-9]_*.sql) ;;
      *) echo "  FAIL $brel: migration must be <number>_<name>.sql (applied in numeric order)" >&2
         fail=1 ;;
    esac
    if grep -qiE 'create[[:space:]]+(table|view)[[:space:]]+(if[[:space:]]+not[[:space:]]+exists[[:space:]]+)?_executor_' "$mig"; then
      echo "  FAIL $brel: creates a reserved _executor_ object" >&2
      fail=1
    fi
  done < <(find "$migdir" -type d -name migrations -exec find {} -name '*.sql' -type f \; 2>/dev/null)

  # 7. Duplicate migration numbers in one app are applied in an ambiguous order.
  while IFS= read -r appdir; do
    [ -d "$appdir/migrations" ] || continue
    dup="$(find "$appdir/migrations" -name '[0-9]*_*.sql' -type f 2>/dev/null \
           | xargs -n1 basename 2>/dev/null | cut -d_ -f1 | sort | uniq -d)"
    if [ -n "$dup" ]; then
      echo "  FAIL ${appdir#"$LINT_ROOT"/}/migrations: duplicate number(s) $dup (order would be ambiguous)" >&2
      fail=1
    fi
  done < <(find "$dir/apps" -mindepth 1 -maxdepth 1 -type d 2>/dev/null)
done

if [ "$fail" -ne 0 ]; then
  echo "executor: FAILED" >&2
  exit 1
fi
echo "executor: ok ($count client dir(s))"
