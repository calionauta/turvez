#!/usr/bin/env bash
# test-decisions.sh — the decision tree's red-proof.
#
# The tree (skills/turvez/references/decision-tree.md) is prose, so there is
# nothing to mutate and nothing a unit test can call. What CAN be proven is the
# contract around it: every branch names an artifact that exists, the artifact's
# gate exists, and the docs and the repo agree on the same facts. That is what
# fails in practice — an engine added without a scaffold, a script renamed, the
# tree pointing at a capability with no code, a doc contradicting the unit it
# says to index.
#
# One scenario per decision, each deterministic and cheap (no network, no CLIs):
#
#   engine:<name>      every engines.json entry is in the tree, the scaffold
#                      and the README, and its declared gate path exists
#   capability-genkit  not an engine, has a scaffold, a compile gate, one pin
#   capability-browser a tool for pages with no API: doc, floor, commands, flags,
#                      and the refusal to be an engine, a dependency or a recipe
#   cmd-turvez      the read-only router: real verbs, and NO write verb
#   capability-traffic the Q1.7 detour: capture is discovery, the deep path
#                      (REA/Frida/Ghidra/binwalk) is refused with a reason, and
#                      "not an automation" is a named outcome, not a gap
#   library-goai       the only model path is a go.mod dependency
#   library-nango      the credential layer has a script and a doc
#   level-1-sandbox    the one-off path has a runner
#   level-2-dagu       the script-shaped path has a doc
#   retrieval-unit     chunk in / parent out is stated the same way everywhere
#   doc-links          no skill/doc names a path that does not exist
#   skill-cache        the always-loaded skill holds no dated facts
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
TREE="$ROOT/skills/turvez/references/decision-tree.md"
SKILL="$ROOT/skills/turvez/SKILL.md"

checks=0
fails=0
ok() { checks=$((checks + 1)); }
bad() { echo "FAIL: $*" >&2; fails=$((fails + 1)); }
need_file() { # path, why
  if [ -e "$ROOT/$1" ]; then ok; else bad "missing $1 ($2)"; fi
}
need_text() { # file, pattern, why
  if grep -qE -e "$2" "$ROOT/$1" 2>/dev/null; then ok; else bad "$1 does not mention '$2' ($3)"; fi
}

json() { python3 -c "import json,sys;d=json.load(open(sys.argv[1]));$2" "$ROOT/engines.json"; }

default_engine="$(json 1 'print(d["default"])')"
engines="$(json 1 'print(" ".join(d["engines"]))')"

# --- engine:<name> ---------------------------------------------------------
# The default is a policy fact, so it must agree across the manifest and the docs.
need_text engines.json "\"default\": \"$default_engine\"" "the manifest declares its own default"
need_text skills/turvez/references/decision-tree.md "\`$default_engine\`" "the tree states the default engine"
need_text README.md "$default_engine" "the README states the default engine"

for e in $engines; do
  need_text engines.json "\"$e\"" "engine listed in the manifest"
  need_text skills/turvez/references/decision-tree.md "$e" "the tree routes to this engine"
  need_text scripts/new-client.sh "$e" "the scaffold supports this engine"
  need_text README.md "$e" "the stack table lists this engine"
  # validate is either a repo script or a documented external command.
  gate="$(json 1 "print(d['engines']['$e']['validate'])")"
  case "$gate" in
    scripts/*) need_file "$gate" "gate declared by engines.json for $e" ;;
    *) need_text docs/script-execution.md "$e" "external gate for $e is documented" ;;
  esac
done

# --- capability-genkit -----------------------------------------------------
# Never an engine; a scaffold, a compile gate, and one pin the docs agree on.
if grep -q '"genkit"' "$ROOT/engines.json"; then
  bad "genkit is an engine in engines.json (it is a capability, docs/genkit.md)"
else
  ok
fi
need_file scripts/new-agent-service.sh "Genkit scaffold (Q1.5)"
need_file scripts/templates/agent-service/main.go.tmpl "scaffold source"
need_file scripts/check-agent-template.sh "scaffold compile gate"
need_text docs/genkit.md "Install and scaffold" "the install path is documented"
need_text skills/turvez/references/decision-tree.md "new-agent-service.sh" "the tree names the scaffold"
need_text README.md '```mermaid' "the README renders the tree"
for q in Q0 Q0.8 Q1.5 Q1.6 Q2 Q4; do
  need_text README.md "$q" "the rendered tree keeps question $q"
done
# The README diagram once kept the old Q3/Q5 numbering after the tree moved on.
for old in 'Q3\.' 'Q5\.'; do
  if grep -qE "$old" "$ROOT/README.md"; then
    bad "README numbers a decision $old (canonical ids are Q0.8 and Q1.6)"
  else ok; fi
done
# A floating @latest would install a Genkit the pinned gate never compiled.
if grep -rq "firebase/genkit/go@latest" "$ROOT/docs" "$ROOT/skills" 2>/dev/null; then
  bad "a Genkit install still says @latest (it must be the pin the gate compiles)"
else
  ok
fi
pinned="$(sed -n 's/.*GENKIT_VERSION:-\(v[0-9][0-9.]*\).*/\1/p' "$ROOT/scripts/check-agent-template.sh" | head -1)"
if [ -n "$pinned" ]; then ok; else bad "check-agent-template.sh has no pinned GENKIT_VERSION"; fi
need_text docs/genkit.md "genkit $pinned" "docs name the version the gate compiles"
need_text docs/genkit.md "go@$pinned" "the documented install uses the gated pin, not @latest"
if grep -qF 'go@${GENKIT_VERSION}' "$ROOT/scripts/new-agent-service.sh"; then
  ok
else
  bad "new-agent-service.sh does not print the pin it reads from the gate"
fi
# The always-loaded skill must not carry a version: it would rot and break the prefix.
if grep -q "$pinned" "$SKILL"; then
  bad "SKILL.md hardcodes $pinned (versions belong in the scaffold/gate, not the loaded prefix)"
else
  ok
fi

# --- capability-browser ----------------------------------------------------
# agent-browser is the answer for data that only exists on a page with no API
# (Q1.7). It is a separate binary: never an engine (engines.json is the engine
# list), never a go.mod dependency, never a recipe step (the dagnats worker is
# distroless and a recipe is JSON over 12 handlers). The doc is the contract, so
# an edit that drops a safety flag fails here instead of at 3am.
BROWSER_MIN_VERSION="${BROWSER_MIN_VERSION:-0.43.0}"
ver_lt() { # a b -> true when a < b
  awk -v a="$1" -v b="$2" 'BEGIN {
    split(a,x,"."); split(b,y,".");
    for (i=1;i<=3;i++) { if ((x[i]+0) < (y[i]+0)) exit 0; if ((x[i]+0) > (y[i]+0)) exit 1 }
    exit 1
  }'
}
need_file docs/browser.md "Q1.7 tool doc (docs/script-execution.md)"
if grep -qE '"(agent-browser|browser)"' "$ROOT/engines.json"; then
  bad "a browser is an engine in engines.json (it is a tool, docs/browser.md)"
else ok; fi
if grep -qi "agent-browser" "$ROOT/go.mod"; then
  bad "agent-browser leaked into go.mod (a separate binary, like Dagu)"
else ok; fi
for phrase in "not an engine" "not a recipe" "distroless" "untrusted" "lightpanda" "$BROWSER_MIN_VERSION"; do
  need_text docs/browser.md "$phrase" "docs/browser.md states it"
done
for cmd in read flow batch webmcp mcp; do
  need_text docs/browser.md "agent-browser $cmd" "the documented command set"
done
for flag in allowed-domains content-boundaries max-output allow-write no-webmcp; do
  need_text docs/browser.md "-$flag" "the safety flag stays in the doc"
done
# Routing: the index, the tree and the diagram must all lead to the doc.
need_text llms.txt "docs/browser.md" "llms.txt routes the tool"
need_text skills/turvez/references/decision-tree.md "docs/browser.md" "the tree routes Q1.7"
need_text docs/script-execution.md "Q1.7" "the level doc asks Q1.7"
need_text README.md "Q1.7" "the rendered tree keeps Q1.7"
need_text skills/turvez/references/windmill.md "agent-browser" "the Windmill node pattern is documented"
# The always-loaded skill carries no version (it would rot and break the prefix).
if grep -q "$BROWSER_MIN_VERSION" "$SKILL"; then
  bad "SKILL.md hardcodes $BROWSER_MIN_VERSION (the floor belongs in docs/browser.md)"
else ok; fi
# Live probe when the CLI is installed: the doc must be usable as written.
if command -v agent-browser >/dev/null 2>&1; then
  v="$(agent-browser --version 2>/dev/null | awk '{print $2}' | head -1)"
  if [ -z "$v" ]; then
    bad "agent-browser is installed but --version printed nothing"
  elif ver_lt "$v" "$BROWSER_MIN_VERSION"; then
    bad "agent-browser $v is older than the documented floor $BROWSER_MIN_VERSION"
  else
    ok
    ref="$(agent-browser skills get core --ref commands 2>/dev/null || true)"
    for cmd in read flow batch webmcp mcp; do
      case "$ref" in
        *"agent-browser $cmd"*) ok ;;
        *) bad "agent-browser $v cannot '$cmd' (docs/browser.md documents it)" ;;
      esac
    done
  fi
else
  echo "test-decisions: agent-browser not installed — CLI probe skipped (doc checks above still ran)"
fi

# --- capability-traffic -----------------------------------------------------
# The Q1.7 detour (docs/traffic-capture.md). mitmproxy/REA are not tools we
# install and not code we ship: the page exists to route a capture to one of the
# Q1.7 answers and to REFUSE the deep path (Frida/Ghidra/binwalk) with a reason,
# so that refusal cannot be quietly softened into "we could try". Every claim
# here is a phrase the doc must keep, or the gate fails instead of a client
# discovering it mid-project.
need_file docs/traffic-capture.md "the Q1.7 capture detour and its refusal"
for phrase in 'Not an automation' 'request_signed' 'distroless' 'REA' 'mitmproxy' \
              'Frida' 'Ghidra' 'binwalk' 'evidence, not a dependency'; do
  need_text docs/traffic-capture.md "$phrase" "docs/traffic-capture.md states it"
done
# It must never become part of the runtime: no capture tool in the engine list,
# no proxy in a recipe, no REA/mitmproxy binary on the worker image path.
if grep -qE '"(mitmproxy|rea|frida)"' "$ROOT/engines.json"; then
  bad "a capture/RE tool is an engine in engines.json (docs/traffic-capture.md)"
else ok; fi
for f in docs/traffic-capture.md docs/browser.md skills/turvez/references/decision-tree.md; do
  if grep -qiE 'ghidra|binwalk|frida' "$ROOT/$f" && ! grep -qiE 'not an automation|do not do this|refus|no home' "$ROOT/$f"; then
    bad "$f names a deep RE tool without the refusal beside it"
  else ok; fi
done
# Routing: the detour is reachable only THROUGH Q1.7, never as a first answer.
need_text docs/browser.md "docs/traffic-capture.md" "the browser doc reaches the detour"
need_text skills/turvez/references/decision-tree.md "docs/traffic-capture.md" "the tree names where this stops being automation"
need_text llms.txt "docs/traffic-capture.md" "llms.txt routes the detour"
need_text README.md "docs/traffic-capture.md" "the rendered tree leads to the refusal"

# --- library-goai ----------------------------------------------------------
# One model path: goai is a dependency; Genkit stays out of the build.
need_text go.mod "zendev-sh/goai" "goai is the only model path"
if grep -q "firebase/genkit" "$ROOT/go.mod"; then
  bad "genkit leaked into go.mod (docs/genkit.md: capability, not a dependency)"
else
  ok
fi
need_text skills/turvez/references/decision-tree.md "goai" "the library gate names goai"

# --- library-nango ---------------------------------------------------------
need_file scripts/nango-connect.sh "operator connects a provider in Nango"
need_file docs/nango.md "credential layer doc"
need_text skills/turvez/references/decision-tree.md "Nango" "the tree routes credentials to Nango"

# --- access-plane-broker ---------------------------------------------------
# One broker per client is the default (docs/access-plane.md §3): the stack must
# scope itself by client, and the shared shape must be an explicit flag rather
# than the thing you get by forgetting to set a variable.
need_file docs/access-plane.md "the access plane doc"
need_text docker-compose.nango.yml "NANGO_CLIENT_ID" "the broker project, containers and volume are scoped per client"
need_text docker-compose.nango.yml "NANGO_PROJECT" "an existing deployment keeps a migration escape hatch"
need_text scripts/setup-nango.sh "NANGO_CLIENT_ID is required" "per-client is the default, not an unwritten rule"
need_text scripts/setup-nango.sh "SHARED broker" "the shared broker is opt-in and labelled"
need_text scripts/extract-client.py "Access plane" "the cutover plan carries ceiling, connections, grants and the plane flip"
need_text skills/turvez/references/nango.md "access.plane" "the skill states the plane, not only runtime"
need_text docs/isolating-a-client.md "NANGO_CLIENT_ID" "the extraction procedure starts a client-scoped broker"

# --- level-1-sandbox -------------------------------------------------------
need_file scripts/sandbox-run.sh "level 1 one-off runner"
need_file docs/sandbox-policy.md "level 1 policy doc"

# --- level-2-dagu ----------------------------------------------------------
need_file docs/script-execution.md "level 2 and engine competition doc"

# --- retrieval-unit --------------------------------------------------------
# The one fact that already drifted once: what is indexed vs what is read.
for f in docs/retrieval.md skills/turvez/references/retrieval.md docs/workflows.md README.md ARCHITECTURE.md; do
  need_text "$f" "reading unit" "the indexing/reading split is stated"
done
for f in docs/retrieval.md skills/turvez/references/retrieval.md docs/workflows.md README.md ARCHITECTURE.md; do
  if grep -qE "(retrieve|returns|Read) whole units" "$ROOT/$f"; then
    bad "$f says whole units are returned/read (the chunk is the routing unit, the parent is read)"
  else ok; fi
done

# --- knowledge-companion --------------------------------------------------
# One provider per client, default none; Foundry is an opt-in appliance on a
# dedicated host, never an engine, and cannot be silently installed.
need_file knowledge.json "machine-readable knowledge provider list"
need_file docs/knowledge.md "knowledge companion boundary and runbook"
need_file scripts/knowledge-pick.sh "recommends the client's knowledge provider"
if [ ! -x "$ROOT/scripts/knowledge-pick.sh" ]; then
  bad "scripts/knowledge-pick.sh is not executable"
else ok; fi
need_text knowledge.json '"default": "none"' "knowledge default is none"
need_text knowledge.json '"foundry"' "Foundry is declared as a provider"
need_text knowledge.json '"requires"' "Foundry's runtime floor is declared"
need_text knowledge.json '"manifest_field": "knowledge"' "the manifest field is declared"
need_text knowledge.json '"triggers"' "triggers live in the machine-readable contract"
need_text knowledge.json '"infra"' "the sensitive client-perimeter rule is declared"
need_text docs/README.md '`knowledge.md`' "the doc index routes to the knowledge guide"
need_text README.md 'docs/knowledge.md' "the README routes to the knowledge guide"
need_text llms.txt 'docs/knowledge.md' "llms.txt routes to the knowledge guide"
need_text docs/knowledge.md '## When the companion earns a place' "the router finds the knowledge trigger section"
need_text docs/knowledge.md '## Installation and runbook' "the knowledge runbook is present"
need_text docs/knowledge.md 'OpenFoundry' "the rejected fork is recorded"
need_text docs/client-spine.md 'knowledge: none' "the manifest template names knowledge"
need_text clients/_template/client.yaml 'knowledge: none' "fresh clients declare knowledge: none"
need_text clients/_template/client.yaml 'infra: operator' "fresh clients declare infra ownership"
need_text docs/knowledge.md 'infra: client' "knowledge guide states the sensitive perimeter flag"
need_text docs/client-spine.md 'infra: client' "client spine states the sensitive perimeter flag"
need_text skills/turvez/references/decision-tree.md 'docs/knowledge.md' "the tree routes knowledge to its doc"
need_text skills/turvez/SKILL.md 'knowledge.json' "the skill names the machine-readable slot"
out="$(cd "$ROOT" && TURVEZ_OPS_DIR="$ROOT" ./scripts/knowledge-pick.sh example-client --documents --json)"
case "$out" in *'"recommended": "retrieval"'*) ok;; *) bad "knowledge-pick --documents should recommend retrieval";; esac
out="$(cd "$ROOT" && TURVEZ_OPS_DIR="$ROOT" ./scripts/knowledge-pick.sh example-client --ontology --json)"
case "$out" in *'"recommended": "foundry"'*) ok;; *) bad "knowledge-pick --ontology should recommend foundry";; esac
# example-client is shared, so foundry must ask for a dedicated host first.
case "$out" in *'"requires_dedicated": true'*) ok;; *) bad "knowledge-pick should flag the dedicated floor";; esac
out="$(cd "$ROOT" && TURVEZ_OPS_DIR="$ROOT" ./scripts/knowledge-pick.sh example-client --json)"
case "$out" in *'"recommended": "none"'*) ok;; *) bad "knowledge-pick without signals should recommend none";; esac

# Policy is data-driven: requirements and triggers come from knowledge.json.
TMPK="$(mktemp -d)"
trap 'rm -rf "$TMPK"' EXIT
mkdir -p "$TMPK/clients/acme" "$TMPK/clients/bad"
cat > "$TMPK/clients/acme/client.yaml" <<'YAML'
client: acme
engine: executor
runtime: dedicated
data_class: sensitive
knowledge: foundry
YAML
out="$(cd "$ROOT" && TURVEZ_OPS_DIR="$TMPK" ./scripts/knowledge-pick.sh acme --json)"
case "$out" in *'"requirements_met": false'*) ok;; *) bad "sensitive foundry without infra should report unmet requirements";; esac
printf 'infra: client\n' >> "$TMPK/clients/acme/client.yaml"
out="$(cd "$ROOT" && TURVEZ_OPS_DIR="$TMPK" ./scripts/knowledge-pick.sh acme --json)"
case "$out" in *'"requirements_met": true'*) ok;; *) bad "sensitive foundry with infra: client should meet requirements";; esac
sed -i 's/knowledge: foundry/knowledge: retrieval/' "$TMPK/clients/acme/client.yaml"
out="$(cd "$ROOT" && TURVEZ_OPS_DIR="$TMPK" ./scripts/knowledge-pick.sh acme --ontology --json)"
case "$out" in *'"declared_mismatch": true'*) ok;; *) bad "declared retrieval with ontology trigger should report mismatch";; esac
cat > "$TMPK/clients/bad/client.yaml" <<'YAML'
client: bad
engine: executor
runtime: shared
knowledge: graphrag
YAML
if (cd "$ROOT" && TURVEZ_OPS_DIR="$TMPK" ./scripts/knowledge-pick.sh bad --json) >/dev/null 2>&1; then
  bad "knowledge-pick should reject an unknown provider"
else
  ok
fi

# --- cube-semantic-layer ----------------------------------------------------
need_file docs/cube.md "Cube Core opt-in metrics architecture guide"
need_text docs/README.md '`cube.md`' "docs index routes Cube architecture"
need_text docs/tooling.md 'Cube Core' "tooling evaluates Cube Core"
need_text docs/tooling.md 'docs/cube.md' "tooling points to Cube integration guide"
need_text README.md 'docs/cube.md' "README routes Cube architecture"
need_text llms.txt 'docs/cube.md' "llms index routes Cube architecture"
need_text docs/eval-strategies.md 'docs/cube.md' "eval/metrics doc points to Cube guide"
need_text docs/cube.md 'POST /cubejs-api/v1/load' "Cube guide states the REST contract"
need_text docs/cube.md 'GET' "Cube guide states the report contract"
need_text docs/cube.md '"valor"' "Cube guide states response shape"
need_text docs/cube.md 'CUBEJS_DEV_MODE' "Cube guide warns about dev auth bypass"
need_text docs/cube.md 'read-only' "Cube guide keeps DB role read-only"
need_text docs/cube.md 'clients/<client>/semantic/' "Cube guide keeps model in git"
need_text docs/cube.md 'no `cube:` manifest slot' "Cube stays architecture-only until triggered"
need_text skills/turvez/SKILL.md 'docs/cube.md' "skill routes Cube architecture"
need_text skills/turvez/references/decision-tree.md 'docs/cube.md' "decision tree routes Cube architecture"

# --- doc-links -------------------------------------------------------------
# Every path a reader is told to open must exist. Placeholders are skipped.
for f in skills/turvez/SKILL.md skills/turvez/references/decision-tree.md llms.txt README.md ARCHITECTURE.md docs/README.md; do
  while read -r p; do
    p="${p%%#*}"; p="${p%/}"
    # Placeholders, and `acme`, the example client that lives in the ops repo.
    case "$p" in ''|*'<'*|*'*'*|*'$'*|*'{'*|clients/acme/*) continue ;; esac
    if [ ! -e "$ROOT/$p" ]; then bad "$f points at a missing path: $p"; else ok; fi
  done < <(grep -oE '(scripts|docs|skills|clients)/[A-Za-z0-9_./-]+' "$ROOT/$f" 2>/dev/null | sort -u || true)
done

# No orphan reference: a file the skill never routes to is dead weight.
for ref in "$ROOT"/skills/turvez/references/*.md; do
  base="$(basename "$ref")"
  if grep -q "references/$base" "$SKILL" "$TREE"; then ok; else bad "orphan reference: references/$base is never referenced"; fi
done

# --- doc-index -------------------------------------------------------------
# docs/README.md is the index for a human who opens the folder, and llms.txt is
# the same set ordered by task for an agent. Both are manual, so both rot the
# same way: a new doc lands and nobody adds a row. This gate makes the rot a
# failure instead of a discovery — every doc in docs/ has a row, and every row
# names a file that exists. It deliberately does NOT check that the "when" text
# is still true (no gate can); it checks the two things a script can.
need_file docs/README.md "the index of docs/ (for humans and agents)"
while read -r doc; do
  base="$(basename "$doc")"
  [ "$base" = "README.md" ] && continue
  if grep -qF "\`$base\`" "$ROOT/docs/README.md" 2>/dev/null; then ok
  else bad "docs/$base has no row in docs/README.md (an unindexed doc is unread)"; fi
done < <(cd "$ROOT" && ls docs/*.md)
# Every doc name in the index must exist, and README.md (root) must lead here.
while read -r base; do
  if [ -f "$ROOT/docs/$base" ]; then ok
  else bad "docs/README.md indexes docs/$base, which does not exist"; fi
done < <(grep -oE '`[a-z0-9-]+\.md`' "$ROOT/docs/README.md" | tr -d '`' | sort -u)
need_text README.md "docs/README.md" "the root README leads to the index"
need_text llms.txt "docs/README.md" "an agent can find the doc index from its task index"

# --- architecture-record ---------------------------------------------------
# ARCHITECTURE.md is the decision record and it drifts the moment the default
# engine moves: it claimed `"default": "windmill"` for a day after the switch,
# because the truth lives in engines.json and the prose is written by hand.
# These are the facts a script CAN check — the choice itself, the engine count,
# and the status line that makes a reversal visible instead of silent.
for f in ARCHITECTURE.md README.md llms.txt skills/turvez/SKILL.md; do
  if grep -qE '"default"[[:space:]]*:[[:space:]]*"[a-z]+"' "$ROOT/$f" 2>/dev/null; then
    claimed="$(grep -oE '"default"[[:space:]]*:[[:space:]]*"[a-z]+"' "$ROOT/$f" | head -1 | grep -oE '"[a-z]+"$' | tr -d '"')"
    if [ "$claimed" = "$default_engine" ]; then ok
    else bad "$f claims default engine \"$claimed\" but engines.json says \"$default_engine\""; fi
  fi
done
# The record must lead with a status line: an undated decision record is
# indistinguishable from a stale one (docs/README.md, gogogo's rule).
need_text ARCHITECTURE.md "Status:" "the decision record opens with its status line"
need_text ARCHITECTURE.md "superseded" "a reversed decision is marked superseded, never rewritten"

# --- cmd-turvez ------------------------------------------------------------
# The router is only safe because it cannot write. That is a property of the
# source, so it is checked as one: the verbs exist, the write verbs do not, and
# the binary must not link the executor packages.
need_file cmd/turvez/main.go "the read-only router (turvez investigate|read|context|check|docs)"
need_file cmd/turvez/main_test.go "the router's invariant tests"
for verb in investigate read context check docs manifest; do
  need_text cmd/turvez/main.go "case \"$verb\"" "turvez $verb is wired"
done
for verb in register approve "run start" "trigger delete"; do
  if grep -q "case \"$verb\"" "$ROOT/cmd/turvez/main.go"; then
    bad "cmd/turvez grew a write verb ($verb): proposals belong to a human"
  else ok; fi
done
for pkg in internal/handlers internal/opshttp internal/access; do
  if grep -q "github.com/calionauta/turvez/$pkg" "$ROOT/cmd/turvez/main.go"; then
    bad "cmd/turvez imports $pkg: a router that can execute is a second orchestrator"
  else ok; fi
done
need_text README.md "cmd/turvez" "the README names the router"
need_text llms.txt "turvez investigate" "an agent can find the router from its task index"
need_text docs/agent-tools.md "turvez" "the agent reference documents the router"
need_text docs/agent-tools.md "turvez manifest" "a wrapper can consume the router as data"
need_text AGENTS.md "cmd/turvez" "the layout lists the router"

# Every branch in the router points at a doc AND an H2 that doc still has. This
# is the shell half of TestTurvezPoints: it runs without a Go toolchain, so a
# doc reorganisation fails the cheap gate too, not only `go test`.
if command -v python3 >/dev/null 2>&1; then
  if ! python3 "$ROOT/scripts/check-turvez-points.py"; then fails=$((fails + 1)); fi
fi

# The LLM clone path: a repo that is only fetched, never built, must still teach
# an agent that the router, the index and the traps exist.
need_text llms.txt "make help" "an agent that only cloned a repo still gets a map"
need_text llms.txt "Traps a fresh clone hits" "the traps a fresh clone hits are written down"
need_text docs/README.md "Traps a fresh clone hits" "the index names the traps section"

# --- discovery + cycle (convention by presence) ----------------------------
# The artefacts exist only in a client that ran discovery or reported a cycle;
# the gates must be documented where an agent reads them, or the next session
# reinvents both.
need_file scripts/check-client-artifacts.sh "discovery + decision-tree gates (convention by presence)"
need_file scripts/metrics-report.py "service-KPI cycle report"
need_file skills/turvez/references/discovery.md "who to interview, with what"
need_file clients/_template/discovery/README.md "the convention in the scaffold"
need_text skills/turvez/SKILL.md "references/discovery.md" "the skill routes to the discovery page"
need_text skills/turvez/references/client-intake.md "references/discovery.md" \
  "intake hands multi-stakeholder work to the discovery page"

# --- proposal questions (fixed instrument + gate) --------------------------
# The questions for IT, legal and leadership were prose-only ("our own
# interview") three times in discovery.md, which is how an agent ends up
# generating a different list per client. The instrument is a file now, and the
# gate refuses a client whose blocking questions are still open.
need_file skills/turvez/references/proposal-questions.md "the fixed instrument for IT/legal/leadership"
need_file scripts/check-perguntas.py "the gate on open blocking questions"
need_file clients/_template/discovery/perguntas.yaml "the per-client answers scaffold"
need_text skills/turvez/references/discovery.md "proposal-questions.md" \
  "discovery names the instrument for audiences 3-5"
need_text skills/turvez/SKILL.md "proposal-questions.md" "the skill routes to the proposal questions"
need_text scripts/check-client-artifacts.sh "perguntas" "the wrapper exposes --perguntas"
# Every question in the instrument must carry a class, or the gate has nothing
# to refuse on and silently passes everything.
for prefix in T G L; do
  if grep -qE "\*\*${prefix}[0-9]+ — (blocking|premise)\.?\*\*" \
       "$ROOT/skills/turvez/references/proposal-questions.md"; then ok
  else bad "proposal-questions.md has no classified ${prefix}* question"; fi
done
need_text skills/turvez/references/proposal-questions.md "bloqueante" \
  "the two classes are named"
need_text skills/turvez/references/proposal-questions.md "premissa" \
  "the two classes are named"
# A gate nobody proved can fail is decoration. The red-proof runs the four
# states that all look like "a YAML file exists".
if python3 "$ROOT/scripts/test_check_perguntas.py" >/dev/null 2>&1; then ok
else bad "scripts/test_check_perguntas.py fails (the perguntas gate does not distinguish states)"; fi

# Two layers called eval; the doc that runs the eval must say which is which.
need_text docs/eval-strategies.md "Service KPI" "the eval doc separates step eval from service KPI"
need_text docs/eval-strategies.md "metrics-report.py" "the KPI layer names its tool"
# A gate in make validate that nobody documents is a gate nobody trusts.
need_text AGENTS.md "check-client-artifacts" "the layout/rules name the discovery gate"

# --- distribution ----------------------------------------------------------
# The distribution page tells a partner what to install. Each of those claims is
# a fact about OTHER repos, so it rots silently: the page keeps naming an install
# line after the artifact is renamed. These check the four that a rename breaks.
need_file docs/distribution.md "how the two skills reach a partner"
need_text docs/README.md "distribution.md" "the doc index routes to the distribution page"
need_text llms.txt "docs/distribution.md" "the task index routes to the distribution page"
# The public skill must not carry the private engine's name: two skills answering
# the same trigger phrase is how a host loads the wrong one.
need_text docs/distribution.md "degustia" "the public skill is named apart from the private engine"
# Two repos, two audiences. A partner sent to the private one hits a 404 and
# learns nothing; the names are one letter apart, so state both.
need_text docs/distribution.md "calionauta/degustia-full" "the private monorepo is named"
need_text docs/distribution.md "git subtree push" "how the public repo is published"
need_text docs/distribution.md "no MCP" "the page states turvez ships no MCP"
need_text docs/distribution.md "guide()" "the page names how the MCP delivers its own script"
# The one install line an operator copies: if the flag or transport is wrong the
# page is worse than no page.
need_text docs/distribution.md "npx skills add calionauta/turvez" "the turvez install line is copyable"
# The renamed-repo redirect is a data leak: the private monorepo used to be called
# `sommelier-ia`, was renamed to `degustia-full`, and GitHub still redirects the old
# name. `npx skills add calionauta/sommelier-ia` resolves, clones the PRIVATE repo,
# finds 4 skills and installs all of them globally. Measured 2026-12-08.
#
# Note the trap this gate fell into once: the rename made `degustia` BOTH the
# public repo name AND the substring of the private skill's new name, so a naive
# grep flagged the correct line. The offending token is the OLD repo name only.
need_text docs/distribution.md "Never" "the renamed-repo leak is called out"
need_text docs/distribution.md "sommelier-ia" "the OLD private repo name is named in the warning"
if grep -E '^\|' docs/distribution.md | grep -qE 'npx skills add [^` ]*sommelier-ia'; then
  bad "distribution.md recommends 'npx skills add .../sommelier-ia' — that clones the PRIVATE repo and installs the engine"
fi
# The partner install line must point at the PUBLIC repo.
need_text docs/distribution.md "npx skills add calionauta/degustia " "the partner skill install points at the public repo"
# An agent that installs the skill must be told how, from the file it reads
# first. Silence here means every install starts with a guess.
need_text llms.txt "npx skills add calionauta/turvez" "the task index carries its own install line"
need_text llms.txt "does not need a clone" "the index separates answering from building"
# The distribution page must cover the hosts people actually run, not just one.
for host in "pi mcp add" "opencode mcp add" "codex mcp add" "claude mcp add"; do
  need_text docs/distribution.md "$host" "distribution names the $host host"
done

# --- skill-cache -----------------------------------------------------------
# SKILL.md is re-read every request: a dated fact there breaks the prefix.
if grep -qE '20[0-9]{2}' "$SKILL"; then
  bad "SKILL.md contains a 4-digit year (dated facts break the stable prefix)"
else
  ok
fi
need_text skills/turvez/SKILL.md "Reading order" "the cache rule is written down"

if [ "$fails" -gt 0 ]; then
  echo "test-decisions: $fails failure(s) across $checks checks" >&2
  exit 1
fi
echo "test-decisions: ok ($checks checks, $(echo $engines | wc -w | tr -d ' ') engine(s), default $default_engine)"
