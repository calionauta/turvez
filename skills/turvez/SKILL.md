---
name: turvez
description: Decide where an automation belongs (turvez recipe vs sandbox one-off vs Dagu vs Windmill vs Executor), then build it with fieldbook, validate, tests, and approval-gated register. Use when the user asks to automate anything — personal or client.
---

# turvez

Repo: consultancy automation runtime. One **client spine** (repo layout,
fieldbook, recipes, evals) and **four declared engines, chosen per client**
(`docs/client-spine.md#choosing-the-engine`), plus a credential layer that is
not an engine. **Executor is the default**: a client lands on one container
with an embedded database, holding its own accounts — nothing else to install
or operate. **dagnats** is the exception for a contract that forbids
agent-written code at runtime (Go worker + 12 typed handlers, `go test` gate).
**Windmill** is the exception for a form/dashboard someone else operates, or
where step replay is required. **Dagu** is level 2 only: recurrent shell jobs.
**Nango is a layer, not an engine** — added only when the credential must live
outside the execution runtime.
You direct, then build. Read `AGENTS.md` first (normative), route via `llms.txt`.
Flows as diagrams: `docs/workflows.md`. First run and traps: `docs/first-run.md`.

When a decision needs the operator, ask **one** question at a time through the
harness `question` tool, with the recommended option first — never a bulk form,
never a free-text essay (`references/decision-tree.md#how-to-ask`).

## Q0 — repo type (before anything else)

- `go.mod` only = template (public). Real clients forbidden — refuse, point to
  `turvez-ops` (`docs/ops-repo.md`) + `scripts/new-client.sh`.
- `TURVEZ_PIN` only = ops repo (private). Validate from the template checkout:
  `OPS=$PWD; cd $TURVEZ_CHECKOUT && WORKFLOWS_DIR=$OPS/clients go test ./clients/`.

## Q0b — which engine

Read `clients/<client>/client.yaml` when the client exists.

| `engine` | Path |
|---|---|
| `executor` (default) | `references/executor.md` — apps under `automation/executor/apps/<app>/`, gate `./scripts/check-executor.sh` |
| `dagnats` (exception) | the build loop below — recipes under `automation/dagnats/` |
| `windmill` (exception) | `references/windmill.md` — flows under `automation/windmill/`, gates `./scripts/check-windmill.sh` + `./scripts/lint-scripts.sh` |
| `dagu` | level 2 only, `docs/script-execution.md` |

What moves a client off the default is a fact about the client, not a taste:

| Signal | Engine |
|---|---|
| the contract forbids code an agent wrote from running at runtime, or requires a closed typed task set proven before a run | `dagnats` |
| someone other than us operates a form/dashboard, or step-level replay is a stated requirement | `windmill` |
| recurrent shell/SSH/rsync/backup on the host, no LLM, no approval, no UI | `dagu` |
| the credential must live outside the runtime (a non-Executor engine, several agents on one connection, or a policy ceiling/audit outside the engine) | add a broker (`nango`) — a **layer** on whichever engine, never a reason to switch engine. Executor's own accounts cover the default; `data_class: sensitive` moves the runtime to the client's perimeter (`docs/access-plane.md`) |

AGPL, "avoid Postgres" and "one binary instead of two" stopped being criteria:
the default is MIT, one container, embedded database.

**Genkit is not an engine.** One engine per client stays. An interactive,
human-watched agent loop (review/rewrite, triage with read-only tools,
extraction with a critic) is a **capability**: a Genkit flow in a Go service,
goai as the only model path, credentials through the engine's accounts (or
Nango when a broker is chosen), and its durable consequence
emitted as a run in the client's engine — `docs/genkit.md`, gate in
`references/decision-tree.md` (Q1.5). Never add `genkit` to `engines.json`.

**Knowledge is a capability, not an engine.** `knowledge:` in `client.yaml` is
`none` (default) | `retrieval` (route-then-read over documents — the fallback,
`references/retrieval.md`) | `foundry` (Helix Foundry read-only companion for
cross-source/ontology/cited Q&A or a client team exploring; requires
`runtime: dedicated`, and for `data_class: sensitive` requires `infra: client` —
both enforced from `knowledge.json`). Decide with
`./scripts/knowledge-pick.sh <client>`; one provider per client; never installed
automatically (`docs/knowledge.md`, `knowledge.json`).

**Metrics semantics are a layer, not an engine.** For a SQL source with
metrics shared by 2+ consumers (BI/apps/agents) or many dimensions, Cube Core
is the opt-in architecture: model in `clients/<client>/semantic/`, read-only DB
role, internal-only API/SQL, Cube Store backup, and a thin adapter from
`metrics.yaml`'s GET `?metrica=<id>` to Cube's POST `/cubejs-api/v1/load`
(`docs/cube.md`). It is not a knowledge provider or document RAG, not
default/scaffolded, and never gets write DB access or model-edit tools through
agents; only on trigger.

Build loop when Q1.5 says "a human is watching":

```bash
./scripts/new-agent-service.sh <client>                 # plan
./scripts/new-agent-service.sh <client> --apply --provider <slug>
# then run the pinned `go get` the scaffold prints, in review (it edits go.mod)
gofmt -l ./cmd/<client>-agent && go build ./... && go test ./...
```

### Language: Go for service and node code, TypeScript for an Executor app

`docs/language-policy.md` is normative. The default engine runs TypeScript
because an app **is** a TypeScript program — that is the engine, not a language
choice. Everything else stays Go:

- Executor app → TypeScript in `automation/executor/apps/<app>/`. `domain/` must
  not import `apps`, so the portable part is engine-free and testable without a
  server (`scripts/check-executor.sh` enforces it). A capability that needs Go
  (goai, a typed service, the worker) is a **service** the app calls as a tool —
  never a second engine, the same pattern `docs/genkit.md` already uses.
- Windmill step → `language: go`, `func main(...) (interface{}, error)`. The
  signature is the contract: the compiler checks it, and Windmill derives the
  input schema and generated UI from it.
- dagnats recipe → JSON over the 12 Go tasks; a new capability is a new Go
  handler (`internal/handlers/`), never "run this script".
- **The only exception:** a Windmill workflow-as-code orchestrator, in
  TypeScript or Python, because Windmill implements `workflow()` /
  `taskScript()` / `taskFlow()` in those languages only. It must contain no
  logic — it sequences Go scripts and branches on their results. `flow.yaml` is
  the default graph; reach for WAC only when YAML expresses the graph badly.
- Never JS/TS/Python/Bash for a node. `./scripts/lint-scripts.sh` fails the build
  on a violation: it compiles the Go, checks `func main`, cross-checks the step's
  `input_transforms`, and rejects a non-Go file that is not a WAC orchestrator.


No `client.yaml` yet → **Executor**, and that needs no confirmation: it is the
default and the light one. Any other engine needs an explicit go-ahead, not a
silent judgement call:

1. State the criterion that applies — `contract forbids agent-written code at
   runtime` / `typed tasks proven before a run` → `dagnats`; `someone else
   operates a form or dashboard` / `step replay required` → `windmill`;
   `recurrent shell job` → `dagu`.
2. Say what it costs and what Executor would do instead.
3. Ask the operator to confirm — then scaffold with `--engine=<name>` and record
   the reason in `client.yaml`.

Do not scaffold dagnats on your own initiative, even when the criteria look
satisfied: the operator owns the trade-off. **Approval gates are not a dagnats
criterion** — both engines have them (Windmill's is better for a non-technical
approver). Never migrate an engine unasked, and never run two engines for one
client.

## Q0b.1 — changing a client's engine

Only when the operator asks, or the criteria visibly changed. Order matters:

1. `./scripts/convert-to-windmill.py <client>` (dagnats → Windmill only; the
   reverse has no converter — rewrite by hand into recipes). It writes to
   `clients/<client>/converted-windmill/` and **never** to `automation/windmill/`.
2. Read the generated `REPORT.md`. Steps marked `TODO(human)` are real work:
   jq→Go and condition predicates are never guessed, and each custom Go
   handler is the long pole — budget it explicitly with the operator.
3. Finish the TODOs, then `wmill flow preview <dir>` per flow.
4. Push **one flow at a time**: `wmill flow push <dir> "f/<client>/<flow>"`.
   Never `wmill sync push` — it deletes remote items missing locally.
5. Only after the flow is green in production, delete `automation/dagnats/` and
   flip `engine:` in `client.yaml`. A half-migrated client keeps both trees and
   fails the contract test on purpose.

Do not treat a generated skeleton as done because it lints. The converter exists
so the mechanical part is honest about what it skipped.

## Q0c — split: ensuring the ops repo exists (skill-driven)

The skill drives repo creation; scripts never run unasked. Order:

1. **Detect.** In this order: `TURVEZ_OPS_DIR` set and valid? cwd has
   `TURVEZ_PIN`? sibling `../turvez-ops` (or another `*-ops`) exists?
   Then read `clients/<client>/client.yaml`. If `engine` is not `dagnats`,
   stop the recipe path and follow `references/windmill.md` (or Dagu level 2).
   If ambiguous (several candidates), ask the operator which one — never guess.
2. **Missing + task needs a real client (or real `personal/`) → propose scaffold:**
   `./scripts/new-ops-repo.sh ../turvez-ops` (exact command, wait).
   Explain: local-only by default; `--github-private` pushes to GitHub.
3. **Client missing inside an existing ops → propose:**
   `TURVEZ_OPS_DIR=<ops> ./scripts/new-client.sh <client>` (exact command, wait).
4. **Existence is enforced by the scripts** (`[ -e ]` → abort, no overwrite):
   re-check with `ls`/`test -e` before proposing, reuse what exists.
5. **`gh` rules:** only ever via explicit `--github-private`; without the flag
   nothing touches network. Require `command -v gh` (see `setup.sh` §6),
   push `--private` only (never public), and only after the operator says
   "pode dar push" (or equivalent). `gh` auth failure → stop, hand the operator
   the printed manual command.

## Q0d — deployment: does this client need its own server?

A dedicated host is a **deployment profile**, not an engine or repo decision
(`docs/deployment-profiles.md`). One of these justifies it, and nothing else:
regulation/residency, the client owns the infra, noisy neighbour, a per-client
upgrade window, or a contract requiring a separate database.

- Profile A (embedded, client's server) / B (managed, your server) / C
  (multi-tenant, productize) — pick per engagement and write it down before the
  first deploy. Default for SMB consulting is **B**.
- `runtime: shared|dedicated` in `client.yaml` records it. Isolation never
  means forking the repo and never means changing the engine.
- **Check reality first, don't trust memory:** `./scripts/verify-isolation.sh`
  prints where each client actually runs and fails when a `dedicated` client has
  no `target.host` or two clients claim one host. `runtime`/`target` used to be
  written and never read; they are now validated by the contract test and this
  script.
- **Moving a client:** `./scripts/extract-client.py <client>` packages it — the
  definitions to carry, the env file to recreate, the trigger ids to disable, and
  the ordered commands plus rollback. It is read-only: it prints, you execute.
  Procedure and traps: `docs/isolating-a-client.md` (dagnats and Windmill paths).
  Definitions come from git; history never moves.
- Windmill adds real cost here: Postgres + workers, AGPL on self-host, EE for
  SSO/audit. Read `docs/deployment-profiles.md#engine-implications-per-profile`
  before promising a dedicated Windmill instance.

## Q0e — answer a question over the client's data

Two jobs, not one. The playbook lives in `references/retrieval.md` (caps, build
shape, anti-patterns); rationale in `docs/retrieval.md`. Ask in order:

1. **System of record** (CRM, ERP, wiki with an API) → call it through Nango;
   never index a copy that goes stale. A tool-choosing agent is Q1.5, not a recipe.
2. **A handful of pages that fit one prompt** → **CAG**: long context in a stable
   prefix, KV cache precomputed and reused, not re-read per query. Only while the
   corpus holds still; version the cache by corpus digest.
3. **Documents** → **route-then-read**: classify the query (identifiers → BM25;
   natural language → BM25 + small dense, RRF, optional rerank); index chunks
   (~256-512 tokens) that remember their parent; **read the parent**; hard token
   budget with a per-model calibrated cutoff (never a copied 0.35) and an
   explicit "not found"; eval 30-50 questions + 5-10 refusals; vectors inside
   Bleve only when the eval proves lexical + synonyms miss.

Never promise "RAG" without the eval, and never "top 5" as a safety limit.
"Inject the knowledge into the attention instead" (AtlasKV and friends) is not a
rung: it needs a per-backbone fine-tune on a GPU we do not have, and its own
authors report that flattening triples kills multi-hop.

**Bounded, not immune:** measure worst-case tokens, reranker p95 and false
refusals; tokenizer drift and PDF tables still bite.

## When to use

Any "automate X" request — personal (`personal/`) or client (`<client>/`).
Direct FIRST via `references/decision-tree.md`; build here only if level 0.
Methodology questions (discover, scope, runbook): see `references/methodology.md`.

## Tooling map

| Script / target | When |
|---|---|
| `scripts/setup.sh [--init]` | first checkout, env files |
| `scripts/doctor.sh` / `make doctor` | ports, NATS target, workers, stuck runs, console |
| `scripts/new-ops-repo.sh`, `scripts/new-client.sh` | ops repo and client scaffold (confirm first) |
| `scripts/clients-root.sh`, `scripts/eval-dir.sh` | resolve the client / eval dir (clients or legacy workflows) |
| `scripts/check-windmill.sh` | Windmill lint gate, no worker needed |
| `scripts/lint-scripts.sh` | local script gate: compiles Go nodes, checks `func main`, flow bindings, and the Go-only language policy (no server) |
| `scripts/setup-nango.sh [--up/--down] [--shared]` | check or spin up Nango; per-client needs `NANGO_CLIENT_ID`, `--shared` is pilots only |
| `scripts/nango-connect.sh <client> --provider <slug> [--link] [--open]` | operator authorises a provider in Nango; prints link + exact names (`--link` mints a 30-minute connect link) |
| `scripts/connect-remotes.sh [--client <slug>]` | prompt for Windmill/Nango endpoints + secrets, validate read-only, write `~/.secrets/turvez-remotes[-<client>].env`; `--check`, `--print`, `--nango-key` |
| `scripts/verify-isolation.sh` | where every client runs (`runtime`/`target`), read-only; in `make validate` |
| `scripts/check-client-artifacts.sh` | the discovery gates in one entry point: `discovery/*.processo.json` against degustia's own schema (fetched via MCP, never vendored; absent degustia = loud SKIP) and every branch of `decision-tree.yaml` carrying an `origem` (refuses an invented tree). In `make validate` |
| `scripts/metrics-report.py` | the T-04 cycle report from `clients/<c>/metrics.yaml` (service KPIs, not step evals); markdown by design |
| `scripts/degustia-schema.py` | fetches the `processo.json` schema from the degustia MCP; used by the discovery gate |
| `docs/retrieval.md`, `references/retrieval.md` | documents vs systems of record; route-then-read; hard token/candidate caps; calibrated refusal; Nango MCP vs proxy; eval gate |
| `docs/genkit.md` | agent-loop capability (not an engine): Genkit flow in the request, goai as the model path, Nango for tools, durable tail as a run |
| `docs/access-plane.md`, `docs/tooling.md` | the client's **own** agents calling authenticated tools: policy in git vs state in the broker, one broker per client, and when each tool/broker/gateway earns a place |
| `cmd/access-plane` | grant/list/revoke/audit over the Nango adapter + grant manager |
| `scripts/new-agent-service.sh <client>` | Genkit capability scaffold (Q1.5/Q1.6): plan, then `--apply --provider <slug>`; needs a Go checkout |
| `scripts/check-agent-template.sh` | compile/vet gate for that scaffold (pinned Genkit, temp module); runs in CI |
| `scripts/extract-client.py <client>` | package one client for its own server — prints the plan, never executes |
| `scripts/convert-to-windmill.py <client>` | dagnats recipes → Windmill **skeleton** in `converted-windmill/`; TODOs, never a port |
| `scripts/register-workflows.sh` | validate + register (confirm first, dagnats engine) |
| `scripts/sandbox-run.sh` | one-off script, level 1 (no recipe) |
| `scripts/edit-secrets.sh` | decrypt, edit, re-encrypt one client's age file |
| `scripts/rename-workflows.sh --apply` | after changing `naming.json` |
| `scripts/select-cases.py` | dagnats runs -> `cases/cases.json` + `selection.json` |
| `scripts/import-logs.py` | logs (JSONL/CSV/text) -> `cases/logs.csv` for human labels |
| `scripts/label-cases.py` | `--setup`, `--blind`; labels keyed by input hash |
| `scripts/eval-loop.py` | ingest + label + eval + summary (`--skip-label`, `--skip-eval`, `--yes`, `--strict`) |
| `make eval-client` / `eval-client-view` / `eval-loop` | run / UI :15500 / full loop |

Eval options live in `clients/<client>/evals/eval.config.json`: step names, label
fields and values, `schema_extra`, `rubric` (empty = deterministic only) and
`judge.provider` (passed as `--grader`). Cases are deterministic first;
rubric only when no label is possible. The eval layer is engine-agnostic:
`scripts/windmill-job-to-run.py` normalizes a Windmill job into the same shape
`select-cases.py` already reads.

## Reading order (tokens and cache)

This file is re-read on every request, so it is the **stable prefix**: no dated
facts, client names or versions here — those belong in the fieldbook and the
docs. Load **one** reference per decision, after the task text, in this order:
`references/decision-tree.md` first (routing) → the engine file (`windmill.md`,
or the dagnats loop above) → the layer the step needs (`nango.md`,
`retrieval.md`, `auth-layers.md`, `triggers.md`) → `eval-loop.md` at handoff.
When the question is "what should we propose?" rather than "build this now",
start at `references/discovery.md` — method, not mechanics — and only then the
engine file. Before writing the proposal itself, `references/proposal-questions.md`
is what IT, legal and leadership are asked (fixed file, not a prompt) and
`./scripts/check-client-artifacts.sh --perguntas` is the gate on it.
Each reference is self-contained; do not preload several, and cite the path
instead of pasting its text into a prompt.
## Confirm policy (no exceptions)

- `register`, `run start/cancel`, `trigger create/update/enable/disable/delete`, sandbox `--secret-env`: show exact command, wait.
- **Cloning this repo**: only to build, never to answer. Answering "what should we
  propose", "where does this run", "which engine" needs this skill alone — the
  references ship with it. When the task does need the checkout (recipes,
  `validate`, `go test`, a client under `clients/`), say why in one sentence, show
  the clone command, and wait. Never clone silently, and never treat "no clone" as
  "cannot answer": fall back to the references and say which parts are quoted
  rather than checked against the tree.
- Repo-creating ops: `new-ops-repo.sh`, `new-client.sh`, `gh repo create`
  (any push): show exact command, wait. Recipe edits inside an existing
  client stay in the build loop below — no per-write confirm.
- New Go handler: propose only, human lands (table tests required).
- Secrets by NAME only. Never print values.
- SaaS OAuth integrations: use **Nango** (`references/nango.md`), never raw tokens in Windmill variables or dagnats recipes. If the **client's own agents** will call those tools, that is the access plane (`docs/access-plane.md`): a ceiling in `catalog/policy.yaml`, one broker per client, grants self-serve — not another engine. Client keys/tokens: never ask for them in chat. Record `deployment.windmill` and `deployment.nango` separately (`cloud` or `self_hosted`) at onboarding — `new-client.sh` asks for each, and `connect-remotes.sh --client <slug>` collects endpoints + secrets. Then ask the operator to authorise via `./scripts/nango-connect.sh <client> --provider <slug> --link --open`.

## New client, from the first message

"Do I automate/integrate X for this client?" — in this order, and stop at the
first step that already answers it:

1. **Is there a `clients/<client>/`?** No → it is a new client, read
   `docs/client-spine.md` then `references/client-intake.md`, and scaffold with
   `./scripts/new-client.sh <client>` **in the ops repo** (never in this
   template — `go test` refuses a real client here). The default engine needs
   no other system; do not propose Windmill, Nango, Postgres or a broker unless
   a signal in the Q0b table above fires.
2. **Has anyone mapped how their work runs?** No fieldbook and no
   `discovery/*.processo.json` → hand the client the **degustia** interview in
   `processo` mode (`references/client-intake.md` §0); do not run discovery
   yourself in this repo. Mapped → ≤2 fact questions + the local degustia
   ranker for a tool choice.
3. **Engine** → Q0b table. Silence means `executor`.
4. **Build** → the loop for that engine (below).
5. **Proposal questions** before a proposal, not before a build:
   `references/proposal-questions.md`. A blocking one still open refuses the
   client (`./scripts/check-client-artifacts.sh --perguntas`).

Degustia is a separate repo and reaches this one in three ways, in order of
preference: the **MCP** (`https://degustia-mcp.calionauta.com/mcp` — wire it
with `pi mcp add degustia --url <URL>`, `opencode mcp add`, or
`claude mcp add --transport http`), the **public skill**
(`npx skills add calionauta/degustia -g`) when the host has no MCP, or a local
checkout beside this one. `scripts/degustia-schema.py` already looks in
`$DEGUSTIA_MCP_CMD`, then `~/Development/degustia/plugin/degustia-mcp.py`, then
`~/degustia/…`, and degrades to a loud SKIP when none is there — so an agent
with no degustia must say so rather than invent a `processo.json`.
Install matrix: `docs/distribution.md`.

## Build loop (level 0 — dagnats engine)

1. Read `clients/<client>/README.md` + closest `clients/_template/*.json`.
   Fieldbook thin or tool choice open? → `references/client-intake.md`
   (no process mapped anywhere → hand the client the degustia interview in
   `processo` mode; otherwise ≤2 fact questions + local degustia ranker).
2. Copy → name `<client><separator><wf>` (separator in `naming.json`) → envelope-tolerant first step `((.data // .) | …)`.
3. `dagnats workflow validate` + `go test ./clients/`.
4. Propose `register` + triggers. Never run unasked.
5. Traps: durations ns or Go strings; `$schema` accepted (optional); `on_failure`→`aux_steps`, no `depends_on` (`docs/writing-recipes.md`).
6. Offer the eval loop at handoff. `new-client.sh` already scaffolds
   `clients/<client>/evals/`; ask whether to generate cases now and whether to run
   the eval. Generating cases is read-only; running costs judge tokens, so it
   needs an explicit yes.

## Build loop (default — executor engine)

Same loop, one surface at a time. `references/executor.md` is the detail file;
this is the order.

1. Scaffold already exists (`new-client.sh` writes one example app). Replace it
   rather than starting from nothing: `index.ts` (entry point — **not**
   `app.ts`), `package.json` (required, pins the `apps` framework), `tools.ts`,
   `requirements.ts`, `providers.ts`, and `migrations/0001_*.sql` when state is
   involved.
2. Business rules go in `domain/`, which must not import `apps` — that is what
   keeps an engine swap cheap, and `scripts/check-executor.sh` fails the build
   if it does. Ship `domain/*.test.ts`: they run under plain `node --test`, no
   server, and the gate executes them.
3. Accounts in `providers.ts` with `hosts` (declaring a `request` without it is
   a runtime error). Use **`app`** accounts for anything unattended — a schedule
   or webhook has no user behind it. `hosts` is what keeps the token from being
   sendable elsewhere; the agent never holds it.
4. Approval where the risk is: `approval: always()` or a function over the
   input. For an imported OpenAPI/GraphQL/MCP router, `withApprovals(router, fn)`
   applies one rule to the whole surface.
5. Schedules take a **mutation**, not a workflow, and an app-scoped schedule
   must target a mutation with no `approval` (the runtime rejects it):
   `appCron({ expression, timezone }, mutation, input)`.
6. Webhooks: verify the signature before parsing, make storage idempotent (the
   engine does not deduplicate or replay), return fast — 45s and 1 MiB limits.
   Anything slow starts a workflow.
7. Gate: `./scripts/check-executor.sh` (structure + domain purity + domain
   tests) and `./scripts/test-check-executor.sh` (proves the gate fires). Deploy
   is per app: `executor apps create --files <dir>` then
   `executor apps deploy --app <id> --files <dir>`. Propose, wait.

## Triggers

A trigger starts a run without a human typing `run start`. One kind per
trigger:

- webhook: `dagnats trigger create <client>.<wf> --webhook=/hooks/<client>/<event> [--secret=…]`
- cron: `--cron="0 9 * * 1-5" --tz=America/Sao_Paulo [--backfill]` (5 fields,
  UTC default; `dagnats trigger test "expr" --count=3` previews)
- NATS subject: `--subject=<subject>`

Webhook is `POST` only, 1 MB, answers `200 ok` asynchronously, and puts the body
in `.data`. With a secret, the caller signs the raw body with
`X-Signature-256: sha256=<hex>`. A disabled trigger answers `200 ok` and does
nothing. Propose `create`/`update`/`enable`/`disable`/`delete` and wait;
`list`, `history` and `test` are read-only. Details:
`references/triggers.md`. OAuth/API keys for SaaS APIs: `references/nango.md` and `references/auth-layers.md`.
Windmill clients: `references/windmill.md` (test gate, Go scripts, YAML, replay).

## Eval loop (after the automation runs)

Full sequence, flags and troubleshooting: `references/eval-loop.md`.

1. **Read-only first.** `DAGNATS_NATS_URL=... dagnats run list --workflow=<client>.<wf>`
   and `run inspect` show what actually ran. Never start runs to “get data” —
   ask, because runs have side effects.
2. **Generate cases.** `python3 scripts/select-cases.py --dagnats --out
   clients/<client>/evals/cases --include-ok 3`. It picks failures, retries, gate
   rejections and malformed output, dedupes by hash, and writes
   `selection.json`. Read-only. Logs only, with no run history:
   `python3 scripts/import-logs.py --input logs.jsonl --out clients/<client>/evals`.
3. **Show the numbers, then ask.** “N runs → M cases, reasons X/Y. Run the
   eval? It costs judge tokens.” Do not run the eval unasked.
4. **Run.** `make eval-loop CLIENT=<client> TURVEZ_OPS_DIR=…` does ingest,
   label, eval and summary in one command; `make eval-client` runs only the
   eval; `make eval-client-view` serves the UI at :15500. Report per assertion:
   `is-json` (contract), rubric (quality), label (accuracy).
5. **Label.** First run `label-cases.py --dir clients/<client>/evals --setup` to
   declare fields and values. Then label: enter accepts, unique prefixes or
   1..N pick, any other text is a new value, `skip`/`quit` exit. `--blind`
   hides production suggestions for an unbiased sample. Labels key on the
   input hash and survive regeneration. Ask before editing labels.
6. **Never commit raw cases** unless the recipe redacted before persisting
   (`docs/observability.md`).

## Examples

### Route a HubSpot request

**Input:** "deal qualified → notify #sales, create Notion page; >10k needs approval"
**Output:** level 0 — recipe with native `approval` step; propose validate + register.

### Route a backup script

**Input:** "backup via SSH every night on the client's three servers"
**Output:** level 2 Dagu ad-hoc (`run: ssh …` + retry), NOT a dagnats handler; no repo changes.

## Edge cases

- Engine lacks the feature (e.g. SSH exec): say so, mark workaround, never invent `task:` names.
- Agent loop / autonomous LLM with tools → not a recipe (Q1.5 in `references/decision-tree.md`).
- `llm.complete` output is DATA: validate schema via `transform.json`, never exec it.
- Secret value spotted in recipe/fieldbook: stop, fix to names only, rotate the value.

## Test cases

Should activate: "automate X for me", "create a recipe for client acme", "where do I run this script?", "this client needs its own server", "windmill or dagnats for this one?".
Should NOT activate: "optimize this SQL query" (general coding), "what is dagnats?" (just answer, point to docs).
