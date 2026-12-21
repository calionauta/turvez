#!/usr/bin/env bash
# Scaffold a new client on the neutral spine:
#   clients/<client>/client.yaml            # engine, runtime, target
#   clients/<client>/README.md              # fieldbook
#   clients/<client>/automation/<engine>/   # executor (default), dagnats, windmill, dagu
#   clients/<client>/evals/                 # promptfoo cases
#   env/<client>.env.example                # secret NAMES
#   secrets/<client>/                       # age recipients
#
# Usage (inside template OR ops repo):
#   ./scripts/new-client.sh <client-id>                     # default engine
#   ./scripts/new-client.sh <client-id> --engine=dagnats    # typed/simple work
#   TURVEZ_OPS_DIR=../turvez-ops ./scripts/new-client.sh <client-id>
#
# The default engine is whatever `engines.json` says (`default: executor`), not
# a hardcoded choice here: changing the policy is one edit, and the same file is
# read by the contract test and the validate gate.
# `executor` is the light default: the app holds its own accounts, so a fresh
# client gets no broker and no Postgres. The other engines stay fully supported
# and are chosen with --engine=<name> when the criteria in
# docs/client-spine.md#choosing-the-engine pick one: dagnats when the contract
# forbids agent-written code at runtime, windmill for an operator-facing
# form/dashboard, dagu for script-shaped recurrent host jobs.
#
# Scaffold the engine the criteria pick and record it in client.yaml so the
# manifest can never contradict the tree.
#
# Template sources are read from clients/_template when it exists, else the
# legacy phase-1 workflows/_templates; both layouts keep working.
#
# Template repo guard: only _templates/_template/example-client/ops/personal
# may exist here — anything else aborts with a pointer to docs/ops-repo.md.
set -euo pipefail

CLIENT=""
EX_HOSTING=""
WM_HOSTING=""
NG_HOSTING=""
# The default engine comes from engines.json, not from this script: one place to
# change the policy (docs/client-spine.md#choosing-the-engine).
ENGINES_JSON="$(cd "$(dirname "$0")/.." && pwd)/engines.json"
ENGINE=""
if [ -f "$ENGINES_JSON" ]; then
  ENGINE="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("default",""))' "$ENGINES_JSON" 2>/dev/null || true)"
fi
ENGINE="${ENGINE:-executor}"
for arg in "$@"; do
  case "$arg" in
    --engine=*) ENGINE="${arg#--engine=}" ;;
    --executor=*) EX_HOSTING="${arg#--executor=}" ;;
    --windmill=*) WM_HOSTING="${arg#--windmill=}" ;;
    --nango=*) NG_HOSTING="${arg#--nango=}" ;;
    -*) echo "unknown flag: $arg" >&2; exit 1 ;;
    *) CLIENT="$arg" ;;
  esac
done

# Validate the engine against engines.json (fallback = built-in set, so a
# checkout pinned before engines.json existed still works).
VALID_ENGINES="executor windmill dagnats dagu"
if [ -f "$ENGINES_JSON" ]; then
  VALID_ENGINES="$(python3 -c 'import json,sys; print(" ".join(sorted(json.load(open(sys.argv[1]))["engines"])))' "$ENGINES_JSON" 2>/dev/null || echo "$VALID_ENGINES")"
fi
case " $VALID_ENGINES " in
  *" $ENGINE "*) ;;
  *) echo "bad engine: $ENGINE (known: $VALID_ENGINES — add it to engines.json)" >&2; exit 1 ;;
esac

[ -n "$CLIENT" ] || { echo "Usage: new-client.sh <client-id> [--engine=<$(echo $VALID_ENGINES | tr ' ' '|')>] [--executor=cloud|self_hosted] [--windmill=cloud|self_hosted] [--nango=cloud|self_hosted]" >&2; exit 1; }
[[ "$CLIENT" =~ ^[a-z0-9][a-z0-9-]*$ ]] || { echo "bad client id: $CLIENT (lowercase, digits, dashes)" >&2; exit 1; }

# Per-layer hosting (docs/cloud-remotes.md). The operator answers each layer
# separately; non-interactive scaffolding records the cloud default, and
# --windmill=/--nango= is how a script or an agent answers without a TTY.
ask_hosting() { # layer, current
  local layer="$1" value="${2:-}"
  case "$value" in
    cloud|self_hosted) printf '%s' "$value"; return 0 ;;
    "") ;;
    *) echo "new-client: --$layer must be cloud or self_hosted, got '$value'" >&2; return 1 ;;
  esac
  if [ -t 0 ]; then
    while :; do
      printf '%s hosting [cloud/self_hosted] (cloud): ' "$layer" >&2
      IFS= read -r value || true
      value="${value:-cloud}"
      case "$value" in
        cloud|self_hosted) printf '%s' "$value"; return 0 ;;
        *) echo "  answer cloud or self_hosted" >&2 ;;
      esac
    done
  fi
  printf 'cloud'
}

write_deployment() { # client.yaml, executor value, windmill value, nango value
  python3 - "$1" "$2" "$3" "$4" <<'PY'
import sys
path, ex, wm, ng = sys.argv[1:5]
lines = open(path).read().splitlines()
out, skipping = [], False
for line in lines:
    if skipping:
        if line.strip() and not line.startswith((" ", "\t")):
            skipping = False
        elif not line.strip() or line.startswith((" ", "\t")):
            continue
        else:
            skipping = False
    if line.startswith("deployment:"):
        skipping = True
        continue
    out.append(line)
while out and not out[-1].strip():
    out.pop()
out += ["", "# Per-layer hosting: engine and broker are answered separately.", "deployment:"]
if ex:
    out.append("  executor: %s" % ex)
if wm:
    out.append("  windmill: %s" % wm)
if ng:
    out.append("  nango: %s" % ng)
open(path, "w").write("\n".join(out) + "\n")
PY
}


# Resolve target root: explicit ops dir wins; else current checkout.
if [ -n "${TURVEZ_OPS_DIR:-}" ]; then
  ROOT="$TURVEZ_OPS_DIR"
elif [ -f "TURVEZ_PIN" ]; then
  ROOT="."
else
  ROOT="."
fi

TEMPLATE_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SEP="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["client_workflow_separator"])' "$TEMPLATE_DIR/naming.json")"
ALLOW="^(_templates|_template|example-client|ops|personal)$"

if [ ! -f "$ROOT/TURVEZ_PIN" ] && [ -f "$ROOT/go.mod" ]; then
  # Template checkout: refuse real client names here.
  if ! [[ "$CLIENT" =~ $ALLOW ]]; then
    echo "refusing to create real client '$CLIENT' in the public template repo" >&2
    echo "create it in turvez-ops instead: ./scripts/new-ops-repo.sh ../turvez-ops, then TURVEZ_OPS_DIR=../turvez-ops ./scripts/new-client.sh $CLIENT" >&2
    echo "details: docs/ops-repo.md" >&2
    exit 1
  fi
fi

# Template sources: neutral spine first, phase-1 workflows/_templates second.
TEMPLATES=""
for d in "$TEMPLATE_DIR/clients/_template" "$TEMPLATE_DIR/workflows/_templates"; do
  [ -d "$d" ] && { TEMPLATES="$d"; break; }
 done
[ -n "$TEMPLATES" ] || { echo "no template dir found (clients/_template or workflows/_templates)" >&2; exit 1; }

# Eval skeleton: clients/_template/evals is the current home. The second path is
# NOT dead code — an ops repo pins TURVEZ_REF to a release tag, and releases up
# to v0.1.2 kept the eval template at the repo root (evals/_template). Dropping
# the fallback would break scaffolding from a pinned older checkout.
EVAL_TEMPLATE=""
for d in "$TEMPLATE_DIR/clients/_template/evals" "$TEMPLATE_DIR/evals/_template"; do
  [ -d "$d" ] && { EVAL_TEMPLATE="$d"; break; }
done

C="$ROOT/clients/$CLIENT"
WF="$C/automation/dagnats"
WMW="$C/automation/windmill"
EV="$C/evals"
[ -e "$C" ] && { echo "already exists: $C" >&2; exit 1; }
mkdir -p "$C/automation/$ENGINE" "$EV" "$ROOT/env" "$ROOT/secrets/$CLIENT"

# Engine/runtime manifest (client.yaml) — the single source of truth for where
# and how this client runs (docs/client-spine.md). The template ships
# `engine: windmill`; pin the chosen engine so the manifest never contradicts
# the directory that actually holds the source.
if [ -f "$TEMPLATES/client.yaml" ]; then
  sed "s/TODO-CLIENT/$CLIENT/g; s/^engine: .*/engine: $ENGINE/" "$TEMPLATES/client.yaml" > "$C/client.yaml"
  # The template keeps every engine's target block commented out, and the
  # contract test demands the one the client actually uses: windmill needs
  # `target.workspace` (one workspace per client is the tenancy rule). Activate
  # the chosen engine's block here instead of leaving a client that fails its
  # own test.
  if [ "$ENGINE" = "windmill" ]; then
    python3 - "$C/client.yaml" "$CLIENT" <<'PYWM'
import pathlib, sys
p, cliente = pathlib.Path(sys.argv[1]), sys.argv[2]
linhas = []
vinculo_executor = False
for ln in p.read_text().splitlines():
    # The template ships executor's `base_url` UNcommented (it is the default),
    # so activating windmill's on top of it produces a duplicate key that the
    # loader rejects. Reuse that line for windmill instead of adding another.
    if ln.strip() == "base_url: http://127.0.0.1:4400" and not vinculo_executor:
        ln = "  base_url: https://app.windmill.dev"
        vinculo_executor = True
    elif ln.strip() == "# base_url: https://app.windmill.dev":
        continue
    elif ln.strip().startswith("# workspace:"):
        # Prefix, not equality: sed already substituted TODO-CLIENT.
        ln = f"  workspace: {cliente}"
    linhas.append(ln)
p.write_text("\n".join(linhas) + "\n")
PYWM
  fi
  # `go test` refuses a non-default engine without `engine_reason:`, so a
  # scaffold that omits it hands over a client failing its own contract test —
  # the same shape as the nango comment bug. The template carries the key
  # commented out; this writes it uncommented so the human fills in the clause.
  if [ -f "$ENGINES_JSON" ]; then
    DEF="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("default","executor"))' "$ENGINES_JSON" 2>/dev/null || echo executor)"
    if [ "$ENGINE" != "$DEF" ]; then
      if ! grep -qE '^engine_reason:' "$C/client.yaml"; then
        {
          echo ''
          echo '# Why this client is not on the default engine: name the contract'
          echo '# clause (docs/client-spine.md#choosing-the-engine). go test refuses'
          echo '# a non-default engine while this is empty.'
          printf 'engine_reason: "TODO: why %s and not the default"\n' "$ENGINE"
        } >> "$C/client.yaml"
      fi
    fi
  fi
  # Record where each layer runs, separately (docs/cloud-remotes.md), and only
  # for the layers this client actually uses. The default engine holds its own
  # accounts, so a fresh client is asked about execution and nothing else: a
  # broker is a decision, never scaffold inheritance. A dagnats client is the
  # exception — it has no credential store of its own, so its broker layer is
  # real and is asked about here.
  ex_choice=""
  [ "$ENGINE" = "executor" ] && ex_choice="$(ask_hosting executor "$EX_HOSTING")"
  wm_choice=""
  [ "$ENGINE" = "windmill" ] && wm_choice="$(ask_hosting windmill "$WM_HOSTING")"
  ng_choice=""
  case "$ENGINE" in
    dagnats|windmill) ng_choice="$(ask_hosting nango "$NG_HOSTING")" ;;
    *) [ -n "$NG_HOSTING" ] && ng_choice="$(ask_hosting nango "$NG_HOSTING")" ;;
  esac
  write_deployment "$C/client.yaml" "$ex_choice" "$wm_choice" "$ng_choice"
fi

# Ceiling for the access plane (docs/access-plane.md). Copied empty, and the
# plane stays off in client.yaml: enabling it and declaring providers is a
# decision about who holds the credential, never a scaffold default.
if [ -d "$TEMPLATES/catalog" ]; then
  mkdir -p "$C/catalog"
  cp -R "$TEMPLATES/catalog/." "$C/catalog/"
fi

# Fieldbook from template (placeholder swap; portable upper-case for macOS bash 3.2).
UPPER="$(echo "$CLIENT" | tr 'a-z' 'A-Z')"
sed "s/TODO-CLIENT/$CLIENT/g; s/TODO_SLACK_WEBHOOK_URL/${UPPER}_SLACK_WEBHOOK_URL/g" \
  "$TEMPLATES/FIELDBOOK.md" > "$C/README.md"

# Connection ids the broker assigns (its Connect UI picks them, not us).
# Copied ONLY for a client that uses a broker layer: the default engine keeps its
# own accounts, and scaffolding an empty connections.json there would be the
# broker-shaped substrate this default exists to remove.
# In nango/, not at the client root: a root *.json is a legacy recipe to
# scripts/validate.sh and would be validated as a workflow.
if [ -f "$TEMPLATES/nango/connections.json" ] && [ -n "${ng_choice:-}" ]; then
  mkdir -p "$C/nango"
  sed "s/TODO-CLIENT/$CLIENT/g" "$TEMPLATES/nango/connections.json" > "$C/nango/connections.json"
fi

# Starter recipe (dagnats engine only): copy the cron-job skeleton with the
# client prefix, basename kept so the recipe name matches the file.
if [ "$ENGINE" = "dagnats" ] && [ -f "$TEMPLATES/cron-job.json" ]; then
  sed "s|TODO-CLIENT/|$CLIENT$SEP|g; s/TODO-CLIENT/$CLIENT/g" \
    "$TEMPLATES/cron-job.json" > "$WF/cron-job.json"
fi

# Eval scaffold: cases are generated from run history (see the eval template).
if [ -n "$EVAL_TEMPLATE" ]; then
  cp -R "$EVAL_TEMPLATE/." "$EV/"
  if [ -f "$EV/promptfooconfig.yaml" ]; then
    sed "s/TODO-CLIENT/$CLIENT/g" "$EV/promptfooconfig.yaml" > "$EV/promptfooconfig.yaml.tmp" \
      && mv "$EV/promptfooconfig.yaml.tmp" "$EV/promptfooconfig.yaml"
  fi
fi

# Env template (names only).
UPPER_ENV="$(echo "$CLIENT" | tr 'a-z' 'A-Z')"
{
cat <<EOF
# Secret NAMES for $CLIENT. Copy to env/$CLIENT.env (gitignored) and fill values,
# or encrypt: age -r age1YOURPUBLICKEY -o secrets/$CLIENT/env.age env/$CLIENT.env
EOF
case "$ENGINE" in
  executor)
    cat <<EOF
#
# Provider credentials (OAuth and API keys) do NOT go here and do not go in the
# app: connect them once in the Executor dashboard under Accounts, and the app
# attaches them at call time (docs/client-saas-auth.md).
# This file holds only secrets that are ours: a database URL, an internal API
# key, a webhook URL.
${UPPER_ENV}_SLACK_WEBHOOK_URL=
EOF
    ;;
  *)
    cat <<EOF
#
# SaaS OAuth and provider API keys do NOT go here: register the client as a
# Nango connection and let the operator authorise it (docs/nango.md):
#   ./scripts/nango-connect.sh $CLIENT --provider <slug> --link --open
# This file holds the Nango key plus secrets that are ours (webhook URLs,
# internal APIs), never a provider credential.
NANGO_HOST=
NANGO_SECRET_KEY=
${UPPER_ENV}_SLACK_WEBHOOK_URL=
EOF
    ;;
esac
} > "$ROOT/env/$CLIENT.env.example"

cat > "$ROOT/secrets/$CLIENT/.recipients" <<'EOF'
# One age1… public key per line (committed — public keys are public).
# Ask each operator for their key over an authenticated channel first.
EOF

echo "client scaffolded: $C (engine: $ENGINE)"
echo "next:"
echo "  \$EDITOR $C/README.md   # fill §1-3 (context, contacts, systems)"
echo "  \$EDITOR $C/client.yaml # runtime/target (engine is already $ENGINE)"
case "$ENGINE" in
  executor)
    # A working example app, so the default engine is not born empty. An empty
    # automation/executor/ passes its own gate while validating nothing — the
    # same failure the dagu branch below exists to avoid.
    #
    # One app = one directory = one deploy = one rollback. The file names are the
    # runtime's, not ours (checked against executor 2.0.0-beta.80): `index.ts` is
    # the entry point, `package.json` is REQUIRED and must declare the `apps`
    # framework, `migrations/*.sql` provisions the app's SQLite, `skills/<n>/SKILL.md`
    # ships instructions to the agent that reads them.
    APP="$C/automation/executor/apps/example"
    mkdir -p "$APP/domain" "$APP/migrations" "$APP/skills/example"
    cat > "$APP/index.ts" <<'EXECEOF'
import { defineApp, router } from "apps";
import { requirements } from "./requirements";
import { ping } from "./tools";

// The entry point. It wires the app's surface together and must be the default
// export: this file is what the runtime compiles and deploys.
export default defineApp(requirements, {
  tools: router({ ping }),
});
EXECEOF
    cat > "$APP/package.json" <<'EXECEOF'
{
  "name": "TODO-CLIENT-example",
  "private": true,
  "type": "module",
  "dependencies": {
    "apps": "@@FRAMEWORK_VERSION@@"
  }
}
EXECEOF
    cat > "$APP/requirements.ts" <<'EXECEOF'
// Accounts this app needs. Executor asks the operator to connect each one and
// attaches the credential at call time; the agent never sees it.
//
// Empty is correct for a new app: declaring an account is a decision, made when
// a tool actually calls the service. The shape is `user` (each caller links their
// own) or `app` (one shared account for the whole app):
//
//   import { github } from "./providers";
//   export const requirements = { user: { accounts: { github } } };
//
// `app` accounts are what an unattended schedule or a webhook can use — a `user`
// account is absent when nobody is calling.
export const requirements = {};
EXECEOF
    cat > "$APP/providers.ts" <<'EXECEOF'
// Where a provider is declared: its auth method, its hosts and its setup
// help. Kept commented so a fresh app deploys with no account, and so the first
// connection is a deliberate edit.
//
// `hosts` is not decoration: credentials go only to those hosts, and declaring a
// `request` requires it (the runtime refuses a provider that omits it), so a bug
// in tool code cannot send the token somewhere else.
//
// import { defineProvider, oauth2 } from "apps";
//
// export const github = defineProvider({
//   name: "GitHub",
//   auth: {
//     oauth: oauth2({
//       authorizationUrl: "https://github.com/login/oauth/authorize",
//       tokenUrl: "https://github.com/login/oauth/access_token",
//       scopes: ["repo"],
//     }),
//   },
//   hosts: ["api.github.com"],
// });
export {};
EXECEOF
    cat > "$APP/tools.ts" <<'EXECEOF'
import { object, query, string } from "apps";
import type { QueryContext } from "apps";
import type { requirements } from "./requirements";

// A query reads, a mutation writes. Every exported tool is reachable by the agent
// through the `execute` tool, so a risky one is gated where it is declared:
//
//   import { always } from "apps/operations/approval";
//   { ..., approval: always() }
//
// The rule can see the input, so "refunds over 10k need approval" is one line in
// the tool, not a second workflow.
export const ping = query(
  {
    description: "Smoke check: echoes the input back",
    input: object({ message: string() }),
    output: object({ ok: boolean(), message: string() }),
  },
  async (_ctx: QueryContext<typeof requirements>, { message }) => ({
    ok: true,
    message,
  }),
);
EXECEOF
    cat > "$APP/domain/ping.ts" <<'EXECEOF'
// Portable domain code: types, rules, pure functions. It must not import `apps`
// (scripts/check-executor.sh fails the build when it does) — this is the layer
// that survives an engine change and is testable with no server.
export function normaliseMessage(message: string): string {
  return message.trim();
}
EXECEOF
    cat > "$APP/migrations/0001_init.sql" <<'SQLEOF'
-- App storage: numbered .sql files applied in order at deploy, in one
-- transaction, BEFORE the new version activates. Read and write it with ctx.sql.
-- Never edit an applied file (it is recorded by content hash) — add 0002_*.
-- Tables and views prefixed `_executor_` are reserved.
CREATE TABLE IF NOT EXISTS run_log (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  kind TEXT NOT NULL,
  ran_at TEXT NOT NULL DEFAULT (datetime('now'))
);
SQLEOF
    cat > "$APP/skills/example/SKILL.md" <<'SKILLEOF'
---
name: TODO-CLIENT-example
description: What this app does, and when an agent should reach for it.
---

# TODO replace with the real skill

Write what the agent cannot infer from the tool descriptions:

1. The order to call the tools in, and what to do when a step fails.
2. What to tell the person — and what NOT to say (never present stale data as new).
3. Which values are ambiguous and must be asked for rather than guessed.

The frontmatter `name` and `description` are what the agent sees first; keep the
description one sentence about *when* to use it, not *what* the app is.
SKILLEOF
    # The `apps` dependency must match the framework version the HOST reports, so
    # it is a fact per host, not a constant here: `executor apps framework`.
    FRAMEWORK_VERSION="${EXECUTOR_FRAMEWORK_VERSION:-2.0.0-beta.80}"
    sed -i.bak "s/TODO-CLIENT/$CLIENT/g; s/@@FRAMEWORK_VERSION@@/$FRAMEWORK_VERSION/" \
      "$APP/package.json" "$APP/skills/example/SKILL.md"
    rm -f "$APP/package.json.bak" "$APP/skills/example/SKILL.md.bak"
    echo "  example app: $APP (index.ts + package.json + tools.ts + domain/ + migrations/ + skills/)"
    echo "  ./scripts/check-executor.sh   # structural gate, no server needed"
    echo "  confirm the framework version: executor apps framework   (package.json -> dependencies.apps, now $FRAMEWORK_VERSION)"
    echo "  deploy: executor apps create --name ... --files $APP && executor apps deploy --app <id> --files $APP"
    echo "  connect provider credentials under Accounts in the dashboard — never paste a key into an app"
    echo "  evals: $EV  (a run is normalized to the same shape select-cases.py reads)"
    ;;
  dagnats)
    echo "  dagnats workflow validate $WF/*.json"
    echo "  cd $TEMPLATE_DIR && WORKFLOWS_DIR=$ROOT/clients go test ./clients/"
    echo "  evals: $EV  (generate cases: scripts/select-cases.py --dagnats --out $EV/cases; label: scripts/label-cases.py --dir $EV)"
    ;;
  windmill)
    # An example flow, so the default engine is not born empty. An empty
    # automation/windmill/ lints "ok" (there is nothing to check), which reads as
    # a passing gate while validating nothing.
    #
    # The node is Go on purpose: script nodes are Go in this repo
    # (docs/language-policy.md). Windmill infers the input schema and the
    # generated UI from `func main`'s signature, so the types are checked by the
    # compiler instead of guessed by an LLM.
    mkdir -p "$WMW/example-flow"
    cat > "$WMW/example-flow/flow.yaml" <<'WMFLOWEOF'
# Example flow — replace with the real one.
# `input_transforms` is REQUIRED by the flow schema even when a step takes no
# arguments; omitting it makes `wmill lint` reject the whole flow.
summary: "TODO replace with the real flow summary"
value:
  modules:
    - id: step_one
      summary: first step
      value:
        type: rawscript
        language: go
        input_transforms: {}
        content: '!inline step_one.go'
WMFLOWEOF
    cat > "$WMW/example-flow/step_one.go" <<'WMGOEOF'
package inner

// main is the step entrypoint. Its parameters become the step's input schema
// and generated UI; it must return (interface{}, error).
// Secrets stay in workspace variables — read them with the Windmill Go client,
// never inline here.
func main() (interface{}, error) {
	return map[string]any{"ok": true}, nil
}
WMGOEOF
    echo "  put the flows under $WMW (wmill flow push one item at a time)"
    echo "  script nodes are Go; TS/Python only for a WAC orchestrator (docs/language-policy.md)"
    echo "  read skills/turvez/references/windmill.md first: never \`wmill sync push\`"
    echo "  ./scripts/check-windmill.sh   # lint gate, then wmill flow preview"
    echo "  ./scripts/lint-scripts.sh     # compile + binding gate, no server needed"
    echo "  evals: $EV  (normalize a job: scripts/windmill-job-to-run.py --job-id <id> --out run.json)"
    ;;
  dagu)
    # A DAG example, because a client folder with an empty automation/dagu/ fails
    # validation (there is nothing to validate) and the operator would not know
    # whether the scaffold or their work was wrong.
    cat > "$C/automation/dagu/nightly.yaml" <<'DAGUEOF'
# Example DAG — replace with the real one. Level 2 only: script-shaped recurrent
# jobs (docs/script-execution.md). dagu is not a product surface.
steps:
  - name: fetch
    command: echo "replace with the real command"
  - name: report
    command: echo "replace with the real command"
    depends: [fetch]
DAGUEOF
    echo "  put the DAGs under $C/automation/dagu (level 2: docs/script-execution.md)"
    echo "  evals: $EV"
    ;;
esac
echo "  knowledge: none (default). If the ask is documents or cross-source Q&A, read docs/knowledge.md and run:"
echo "             ./scripts/knowledge-pick.sh $CLIENT [--documents|--cross-source|--ontology] --json"
