#!/usr/bin/env bash
# validate.sh — run every engine gate that applies to this checkout.
#
# engines.json declares the engines (docs/client-spine.md), so `make validate`
# cannot be a single engine's validator: a Windmill-only ops repo has no dagnats
# recipes and must still pass, and a dagnats repo must not be forced to install
# wmill.
#
# What runs:
#   dagnats   -> `dagnats workflow validate` for every recipe (needs the CLI)
#   windmill  -> `scripts/check-windmill.sh` (needs the wmill CLI)
#   executor  -> `scripts/check-executor.sh` (no server, no CLI)
#   dagu      -> YAML + DAG shape check (no dagu binary assumed)
#
# A gate is skipped, not failed, when its engine has no source in this
# checkout. If client folders exist but NO engine has any source, that is a
# real failure: the checkout is malformed. The per-client structural rules
# (client.yaml present, engine dir matches the manifest, one engine per client)
# are `go test ./clients/`'s job, not this script's — except for the rule added
# at the end: a client that declares the DEFAULT engine and has no source for it
# is a broken gate, not a draft.
#
# Usage:
#   ./scripts/validate.sh
#   TURVEZ_OPS_DIR=../turvez-ops ./scripts/validate.sh
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="${TURVEZ_OPS_DIR:-$(cd "$HERE/.." && pwd)}"

# Both roots may exist during a migration. clients-root.sh picks the live one;
# the legacy root is still scanned so a half-migrated checkout is fully
# validated instead of silently skipping the old files.
LIVE_ROOT="$(TURVEZ_OPS_DIR="$ROOT" "$HERE/clients-root.sh")"
ROOTS=("$LIVE_ROOT")
LEGACY="$ROOT/workflows"
case "$LIVE_ROOT" in */workflows) LEGACY="" ;; esac
[ -n "$LEGACY" ] && [ -d "$LEGACY" ] && ROOTS+=("$LEGACY")

shopt -s nullglob
recipes=()
for root in "${ROOTS[@]}"; do
  [ -d "$root" ] || continue
  for d in "$root"/*/; do
    [ -d "$d" ] || continue
    d="${d%/}"
    # Template sources are validated by `go test` (they carry TODO-CLIENT
    # placeholders); they are not clients and hold no real automation.
    case "$(basename "$d")" in _template|_templates) continue ;; esac
    for f in "$d"/automation/dagnats/*.json; do
      [ -e "$f" ] && recipes+=("$f")
    done
    # Legacy flat layout: <client>/*.json, but never automation/<engine>/*.
    for f in "$d"/*.json; do
      [ -e "$f" ] && recipes+=("$f")
    done
  done
done

runs=0
failed=0

# --- engine pin ------------------------------------------------------------
# go.mod, the server container and the CLI install line must name the same
# dagnats version: a server older than the linked client libraries rejects
# recipe fields the tests accept, and that surfaces at run time. Checked on the
# template checkout (where the code lives), not on TURVEZ_OPS_DIR, whose
# TURVEZ_PIN pins the engine for its own tree.
if ! pin_out="$("$HERE/check-dagnats-pin.sh" "$(cd "$HERE/.." && pwd)" 2>&1)"; then
  printf '%s\n' "$pin_out" >&2
  failed=1
fi

# --- executor -------------------------------------------------------------
# Collected before the dagnats/windmill gates so a checkout whose only engine is
# the default does not fall through to "no automation source" — the bug that left
# dagu clients unvalidated when that engine was added.
EX_JSON="$ROOT/engines.json"
[ -f "$EX_JSON" ] || EX_JSON="$(cd "$HERE/.." && pwd)/engines.json"
DEFAULT_ENGINE="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get("default",""))' "$EX_JSON" 2>/dev/null || true)"

ex_dirs=()
for root in "${ROOTS[@]}"; do
  [ -d "$root" ] || continue
  while IFS= read -r d; do
    [ -n "$d" ] && ex_dirs+=("$d")
  done < <(find "$root" -type d -path '*/automation/executor' -prune -print 2>/dev/null | sort)
done

# --- dagnats --------------------------------------------------------------
if [ "${#recipes[@]}" -gt 0 ]; then
  if ! command -v dagnats >/dev/null 2>&1; then
    pinned="$(awk '$1=="github.com/danmestas/dagnats"{print $2}' "$HERE/../go.mod" 2>/dev/null | head -1)"
    echo "validate: ${#recipes[@]} dagnats recipe(s) found but the dagnats CLI is missing" >&2
    echo "  install: go install github.com/danmestas/dagnats/cmd/dagnats@${pinned:-latest}" >&2
    exit 1
  fi
  for f in "${recipes[@]}"; do
    echo "== $f"
    dagnats workflow validate "$f" || failed=1
  done
  runs=$((runs + 1))
fi

# --- windmill -------------------------------------------------------------
wm_dirs=()
for root in "${ROOTS[@]}"; do
  [ -d "$root" ] || continue
  while IFS= read -r d; do
    [ -n "$d" ] && wm_dirs+=("$d")
  done < <(find "$root" -type d -name windmill -prune -print 2>/dev/null)
done

# --- dagu ----------------------------------------------------------------
# dagu is a declared engine (engines.json) but was never collected, so a dagu
# client fell through to "no automation source" and failed validation — the
# engine existed in the scaffold and the contract test while the gate that
# decides whether a client is valid did not know it.
dagu_dags=()
for root in "${ROOTS[@]}"; do
  [ -d "$root" ] || continue
  while IFS= read -r f; do
    [ -n "$f" ] && dagu_dags+=("$f")
  done < <(find "$root" -path '*/automation/dagu/*' \( -name '*.yaml' -o -name '*.yml' \) -print 2>/dev/null | sort)
done

if [ "${#wm_dirs[@]}" -gt 0 ]; then
  echo "== windmill (${#wm_dirs[@]} dir(s))"
  # The gate must lint the dirs we just found. If it reports none, it looked at
  # the wrong checkout and would otherwise pass while validating nothing.
  wm_out="$("$HERE/check-windmill.sh" 2>&1)" || failed=1
  printf '%s\n' "$wm_out"
  case "$wm_out" in
    *"no windmill directories"*)
      echo "validate: ${#wm_dirs[@]} windmill dir(s) found but the lint gate saw none" >&2
      failed=1
      ;;
  esac
  # Local script gate: catches undefined variables, unused imports, and flow-to-script
  # signature mismatches that wmill lint passes (docs/spike-local-script-gate.md).
  echo "== windmill scripts"
  if ! script_out="$(TURVEZ_OPS_DIR="$ROOT" "$HERE/lint-scripts.sh" 2>&1)"; then
    printf '%s\n' "$script_out" >&2
    failed=1
  else
    printf '%s\n' "$script_out"
  fi
  runs=$((runs + 1))
fi

if [ "${#ex_dirs[@]}" -gt 0 ]; then
  echo "== executor (${#ex_dirs[@]} dir(s))"
  if ! ex_out="$(TURVEZ_OPS_DIR="$ROOT" "$HERE/check-executor.sh" 2>&1)"; then
    printf '%s\n' "$ex_out" >&2
    failed=1
  else
    printf '%s\n' "$ex_out"
  fi
  runs=$((runs + 1))
fi

if [ "${#dagu_dags[@]}" -gt 0 ]; then
  echo "== dagu (${#dagu_dags[@]} DAG(s))"
  # No dagu binary is assumed (level 2 only, docs/script-execution.md). The gate
  # checks the two things that actually break: the file is valid YAML and it has
  # the steps dagu needs to be a DAG at all.
  if ! command -v python3 >/dev/null 2>&1; then
    echo "validate: ${#dagu_dags[@]} dagu DAG(s) found but python3 is missing for the YAML check" >&2
    failed=1
  else
    for f in "${dagu_dags[@]}"; do
      if out="$(python3 - "$f" <<'PY' 2>&1
import sys
try:
    import yaml
except ImportError:
    print("SKIP")
    sys.exit(0)
try:
    doc = yaml.safe_load(open(sys.argv[1]))
except Exception as exc:
    print("invalid YAML: %s" % exc)
    sys.exit(1)
if not isinstance(doc, dict):
    print("not a mapping")
    sys.exit(1)
if not doc.get("steps"):
    print("no steps")
    sys.exit(1)
PY
)"; then
        case "$out" in
          SKIP) : ;;
          *) echo "  ok $f" ;;
        esac
      else
        echo "  $f: $out"
        failed=1
      fi
    done
  fi
  runs=$((runs + 1))
fi

if [ "$failed" -ne 0 ]; then
  echo "validate: FAILED" >&2
  exit 1
fi

# --- the default engine must have source ----------------------------------
# A client that declares an engine and has no automation/<engine>/ is normally a
# draft (`go test ./clients/` logs it). It is NOT a draft when the engine is the
# default: the scaffold installs one, so an empty default means that client's
# gate validates nothing while reading green — the failure mode that once made
# an unsupported dagu client look supported.
if [ -n "$DEFAULT_ENGINE" ]; then
  for root in "${ROOTS[@]}"; do
    [ -d "$root" ] || continue
    for d in "$root"/*/; do
      [ -d "$d" ] || continue
      name="$(basename "$d")"
      case "$name" in _template|_templates) continue ;; esac
      mf="$d/client.yaml"
      [ -f "$mf" ] || continue
      declared="$(awk -F: '$1=="engine"{v=$2; sub(/#.*/,"",v); gsub(/[[:space:]"]/,"",v); print v; exit}' "$mf" 2>/dev/null)"
      [ "$declared" = "$DEFAULT_ENGINE" ] || continue
      src="$d/automation/$DEFAULT_ENGINE"
      if [ ! -d "$src" ] || [ -z "$(ls -A "$src" 2>/dev/null)" ]; then
        echo "validate: $name declares the default engine ($DEFAULT_ENGINE) but ${src#"$ROOT"/} has no source" >&2
        echo "  scaffold one: TURVEZ_OPS_DIR=$ROOT ./scripts/new-client.sh $name" >&2
        failed=1
      fi
    done
  done
fi

if [ "$failed" -ne 0 ]; then
  echo "validate: FAILED" >&2
  exit 1
fi

# --- discovery + decision trees + proposal questions (presence) ------------
# A client that ran a discovery interview has `clients/<c>/discovery/*.processo.json`
# (validated against degustia's own schema, fetched via MCP), optionally a
# `decision-tree.yaml` whose every branch says where it came from, and
# `perguntas.yaml` while a proposal is being written (a blocking question still
# open refuses the client — the answer changes what is being sold). A client
# without the folder is untouched — that is why this can run on every checkout
# without asking anyone to opt in. Degustia absent is a loud SKIP, not a failure;
# TURVEZ_DISCOVERY_STRICT=1 turns that skip into a failure for CI.
# The schema gate's own transports, proved before they are relied on: a broken
# transport goes quiet, and quiet is indistinguishable from "nothing to check".
echo "== degustia schema transports"
if ! schema_out="$(python3 "$HERE/test-degustia-schema.py" 2>&1)"; then
  printf '%s\n' "$schema_out" >&2
  failed=1
else
  printf '%s\n' "$schema_out"
fi

echo "== discovery + decision trees + proposal questions"
# CI sets TURVEZ_DISCOVERY_STRICT=1: there, a "degustia unavailable" skip would
# hide a broken contract forever. The schema gate now reaches the public MCP
# over HTTP, so strictness no longer depends on a local checkout.
if ! art_out="$("$HERE/check-client-artifacts.sh" "$ROOT" 2>&1)"; then
  printf '%s\n' "$art_out" >&2
  failed=1
else
  printf '%s\n' "$art_out"
fi

if [ "$failed" -ne 0 ]; then
  echo "validate: FAILED" >&2
  exit 1
fi

if [ "$runs" -eq 0 ]; then
  # No engine source. Fine for a bare template checkout with no client folders;
  # a malformed checkout when client folders exist.
  clients=0
  for root in "${ROOTS[@]}"; do
    [ -d "$root" ] || continue
    for d in "$root"/*/; do
      [ -d "$d" ] || continue
      case "$(basename "$d")" in _template|_templates) continue ;; esac
      clients=$((clients + 1))
    done
  done
  if [ "$clients" -gt 0 ]; then
    echo "validate: $clients client folder(s) but no automation source" >&2
    echo "  expected <root>/<client>/automation/{dagnats,windmill,dagu}/" >&2
    exit 1
  fi
  echo "validate: no automation source in this checkout (nothing to validate)"
  exit 0
fi

echo "validate: ok (${#recipes[@]} dagnats recipe(s), $runs engine gate(s))"
