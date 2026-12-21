#!/usr/bin/env bash
# knowledge-pick.sh — recommend the per-client knowledge provider (docs/knowledge.md).
#
# Usage:
#   ./scripts/knowledge-pick.sh <client> [--documents] [--cross-source]
#       [--client-team] [--ontology] [--json]
#
# Read-only: it never edits client.yaml or installs anything. Flags are client
# facts from discovery; the trigger rules and runtime checks live in
# knowledge.json. The manifest field `knowledge:` (default none) is the source
# of truth once declared. With TURVEZ_OPS_DIR set, the manifest is read there.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OPS="${TURVEZ_OPS_DIR:-$ROOT}"

for arg in "$@"; do
  case "$arg" in
    -h|--help)
      sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
  esac
done

[ -f "$ROOT/knowledge.json" ] || { echo "knowledge-pick: missing $ROOT/knowledge.json" >&2; exit 1; }

exec python3 - "$ROOT/knowledge.json" "$OPS" "$@" <<'PY'
import json, os, re, sys

cfg_path, ops, *args = sys.argv[1:]
cfg = json.load(open(cfg_path, encoding="utf-8"))
providers = cfg.get("providers") or {}
triggers = cfg.get("triggers") or {}
default = cfg.get("default", "none")
manifest_field = cfg.get("manifest_field", "knowledge")
doc = cfg.get("docs", "docs/knowledge.md")

flag_to_trigger = {t.get("flag"): name for name, t in triggers.items()}
json_mode = False
client = None
active = []
for arg in args:
    if arg == "--json":
        json_mode = True
    elif arg in flag_to_trigger:
        name = flag_to_trigger[arg]
        if name not in active:
            active.append(name)
    elif arg.startswith("-"):
        print(f"knowledge-pick: unknown flag {arg} (try --help)", file=sys.stderr)
        sys.exit(2)
    elif client is None:
        client = arg
    else:
        print(f"knowledge-pick: unexpected argument {arg!r}", file=sys.stderr)
        sys.exit(2)

if client is None:
    print("knowledge-pick: missing <client> (try --help)", file=sys.stderr)
    sys.exit(2)

manifest = os.path.join(ops, "clients", client, "client.yaml")
if not os.path.isfile(manifest):
    print(f"knowledge-pick: no manifest at {manifest} (run from the checkout or set TURVEZ_OPS_DIR)",
          file=sys.stderr)
    sys.exit(2)

fields = {}
with open(manifest, encoding="utf-8") as fh:
    for line in fh:
        if not line or line[0].isspace():
            continue
        m = re.match(r"^([A-Za-z_][A-Za-z0-9_]*)\s*:\s*(.*)$", line.rstrip("\n"))
        if not m:
            continue
        value = m.group(2).split("#", 1)[0].strip().strip("\"'")
        fields.setdefault(m.group(1), value)

declared = fields.get(manifest_field, "") or default
if declared not in providers:
    names = " ".join(sorted(providers))
    print(f"knowledge-pick: {manifest} declares {manifest_field}: \"{declared}\" — not one of: {names}",
          file=sys.stderr)
    sys.exit(1)

def when_matches(cond, facts):
    for k, allowed in (cond or {}).items():
        if facts.get(k, "") not in allowed:
            return False
    return True

def missing_requirements(name, facts):
    out = []
    for req in providers[name].get("requires", []):
        when = req.get("when")
        if when and not when_matches(when, facts):
            continue
        value = facts.get(req.get("field", ""), "")
        allowed = req.get("allowed", [])
        if value not in allowed:
            text = f"{req.get('field')}: {'|'.join(allowed)}"
            if when:
                cond = ", ".join(f"{k} in {'|'.join(v)}" for k, v in sorted(when.items()))
                text += f" (when {cond})"
            out.append(text)
    return out

ranked = sorted(
    [(int(triggers[n].get("priority", 0)), n) for n in active],
    reverse=True,
)
suggested = triggers[ranked[0][1]].get("provider", default) if ranked else default
if suggested not in providers:
    print(f"knowledge-pick: knowledge.json trigger points at unknown provider {suggested}", file=sys.stderr)
    sys.exit(1)

def trigger_reason(provider):
    parts = []
    for _, name in ranked:
        t = triggers[name]
        if t.get("provider") == provider:
            parts.append(f"{name}: {t.get('reason') or t.get('flag')}")
    return "; ".join(parts)

declared_mismatch = False
if declared != default:
    rec = declared
    reason = "declared in client.yaml"
    if suggested != default and suggested != declared:
        declared_mismatch = True
        reason += f"; active triggers suggest {suggested} ({trigger_reason(suggested)}) — review before changing"
else:
    rec = suggested
    reason = trigger_reason(rec) if rec != default else cfg.get("no_trigger_reason", "no trigger")

data_class = fields.get("data_class", "")
if rec == "foundry" and data_class == "sensitive":
    reason += "; sensitive: the appliance and its volumes must stay on the client's infrastructure"

missing = missing_requirements(rec, fields)
requires_dedicated = False
for req in providers[rec].get("requires", []):
    if (req.get("field") == "runtime" and "dedicated" in req.get("allowed", [])
            and when_matches(req.get("when"), fields)
            and fields.get("runtime", "") not in req.get("allowed", [])):
        requires_dedicated = True

out = {
    "client": client,
    "declared": declared,
    "recommended": rec,
    "suggested": suggested,
    "declared_mismatch": declared_mismatch,
    "runtime": fields.get("runtime") or None,
    "data_class": data_class or None,
    "infra": fields.get("infra") or None,
    "triggers_active": active,
    "requires_dedicated": requires_dedicated,
    "requirements_met": not missing,
    "missing_requirements": missing,
    "one_provider_per_client": True,
    "reason": reason,
    "doc": doc,
    "manifest_field": manifest_field,
}

if json_mode:
    print(json.dumps(out, ensure_ascii=False))
    sys.exit(0)

print(f"client:      {client}")
print(f"declared:    {declared}  (valid: {' '.join(sorted(providers))})")
print(f"runtime:     {fields.get('runtime') or 'unset'}    data_class: {data_class or 'unset'}    infra: {fields.get('infra') or 'unset'}")
print(f"recommend:   {rec}")
if declared_mismatch:
    print(f"suggested:   {suggested}  (active flags differ from the manifest; do not change silently)")
print(f"why:         {reason}")
if rec == "none":
    print("next:        nothing to add")
else:
    if missing:
        print(f"next:        first set in {manifest}: " + "; ".join(missing))
    docs = providers[rec].get("docs") or [doc]
    print(f"next:        set `{manifest_field}: {rec}` in {manifest}; read {', '.join(docs)}")
    print("             never install automatically")
print(f"record the reason in clients/{client}/README.md (fieldbook)")
PY
