#!/usr/bin/env bash
# test-check-executor.sh — red-proof tests for scripts/check-executor.sh.
#
# A structural gate is worth exactly what its failures are worth: a check that
# passes because it never matches anything reads green forever and proves nothing.
# Each case below plants one defect in a scaffolded client and asserts the gate
# goes red, naming the file. The last case asserts the untouched scaffold is
# green, so "always fails" is not a pass either.
#
# Runs offline: no executor binary, no network, a temp ops root.

set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
GATE="$HERE/check-executor.sh"

pass=0
fail=0

check() { # name, expected-substring, then the mutation already applied
  local name="$1" want="$2"
  local out
  out="$(TURVEZ_OPS_DIR="$TMP" "$GATE" 2>&1)"
  if printf '%s' "$out" | grep -qF "$want"; then
    echo "ok: $name"
    pass=$((pass + 1))
  else
    echo "FAIL: $name — gate did not report '$want'" >&2
    printf '%s\n' "$out" | sed 's/^/    /' >&2
    fail=$((fail + 1))
  fi
}

fresh() {
  TMP="$(mktemp -d)"
  TURVEZ_OPS_DIR="$TMP" "$HERE/new-client.sh" probe >/dev/null 2>&1 || {
    echo "FAIL: scaffold itself failed — cannot test the gate" >&2
    exit 1
  }
  APP="$TMP/clients/probe/automation/executor/apps/example"
}

teardown() { rm -rf "$TMP"; }

# --- the untouched scaffold is green (a gate that always fails is not a gate) --
fresh
if TURVEZ_OPS_DIR="$TMP" "$GATE" >/dev/null 2>&1; then
  echo "ok: untouched scaffold passes"
  pass=$((pass + 1))
else
  echo "FAIL: untouched scaffold fails its own gate" >&2
  TURVEZ_OPS_DIR="$TMP" "$GATE" 2>&1 | sed 's/^/    /' >&2
  fail=$((fail + 1))
fi
teardown

# --- domain/ must not import the app runtime -----------------------------------
# This is the rule that keeps an engine swap cheap; nothing at deploy time
# complains, so the gate is the only thing standing between a portable module and
# a rewrite.
fresh
printf 'import { query } from "apps";\nexport function x() { return query; }\n' > "$APP/domain/bad.ts"
check "domain/ importing 'apps' is rejected" "must stay engine-agnostic"
teardown

# A subpath import is the same violation and a different string.
fresh
printf 'import { always } from "apps/operations/approval";\nexport const a = always;\n' > "$APP/domain/bad.ts"
check "domain/ importing an 'apps/' subpath is rejected" "must stay engine-agnostic"
teardown

# --- entry point --------------------------------------------------------------
# `app.ts` is not the entry point; the runtime compiles index.ts. A file named the
# wrong thing deploys nothing and the gate has to say so.
fresh
mv "$APP/index.ts" "$APP/app.ts"
check "app.ts instead of index.ts is rejected" "no index.ts"
teardown

fresh
printf 'export const nothing = 1;\n' > "$APP/index.ts"
check "index.ts without export default defineApp is rejected" "no 'export default defineApp"
teardown

# --- package.json -------------------------------------------------------------
fresh
rm "$APP/package.json"
check "missing package.json is rejected" "no package.json"
teardown

fresh
printf '{\n  "name": "x",\n  "private": true\n}\n' > "$APP/package.json"
check "package.json without the apps dependency is rejected" 'does not declare an "apps" dependency'
teardown

# --- migrations ---------------------------------------------------------------
# The runtime refuses an unnumbered file and a reserved object; catching it here
# means the operator finds out before the deploy window.
fresh
mv "$APP/migrations/0001_init.sql" "$APP/migrations/init.sql"
check "unnumbered migration is rejected" "must be <number>_<name>.sql"
teardown

fresh
printf 'CREATE TABLE _executor_migrations (x TEXT);\n' > "$APP/migrations/0002_bad.sql"
check "reserved _executor_ table is rejected" "reserved _executor_ object"
teardown

fresh
printf 'CREATE TABLE ok_two (x TEXT);\n' > "$APP/migrations/0001_second.sql"
check "duplicate migration number is rejected" "duplicate number"
teardown

# --- the empty engine dir -----------------------------------------------------
# The bug the dagu gate was written for: a client that declares an engine and has
# no source reads green while validating nothing.
fresh
rm -rf "$APP"
check "empty engine dir is rejected" "no apps/ directory with a deployable app"
teardown

# --- a domain test that fails --------------------------------------------------
# The domain/ purity rule only pays off if the tests actually run. A domain test
# that cannot execute is worse than none: it reads like coverage and proves nothing.
fresh
mkdir -p "$APP/domain"
printf 'import { test } from "node:test";\nimport assert from "node:assert/strict";\ntest("planted", () => { assert.equal(1, 2); });\n' > "$APP/domain/planted.test.ts"
check "a failing domain test is rejected" "domain test fails"
teardown

# --- a domain test that passes is not a failure -------------------------------
fresh
mkdir -p "$APP/domain"
printf 'import { test } from "node:test";\nimport assert from "node:assert/strict";\ntest("green", () => { assert.equal(1, 1); });\n' > "$APP/domain/green.test.ts"
if TURVEZ_OPS_DIR="$TMP" "$GATE" >/dev/null 2>&1; then
  echo "ok: a passing domain test does not fail the gate"
  pass=$((pass + 1))
else
  echo "NOT RED-PROOF: a passing domain test fails the gate (false positive)" >&2
  fail=$((fail + 1))
fi
teardown

# --- a tool the agent cannot reach (NOTE: advisory, must not fail the build) ---
fresh
printf 'export const orphanTool = 1;\n' >> "$APP/tools.ts"
out="$(TURVEZ_OPS_DIR="$TMP" "$GATE" 2>&1)"
rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -qF "never mounts it"; then
  echo "ok: unmounted tool is reported without failing the build"
  pass=$((pass + 1))
else
  echo "FAIL: unmounted tool — expected a NOTE and exit 0, got exit $rc" >&2
  printf '%s\n' "$out" | sed 's/^/    /' >&2
  fail=$((fail + 1))
fi
teardown

echo
if [ "$fail" -ne 0 ]; then
  echo "test-check-executor: $fail failure(s), $pass passed" >&2
  exit 1
fi
echo "test-check-executor: ok ($pass checks)"
