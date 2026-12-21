# turvez — the solo consultancy runtime for durable client automations

Turvez is built for forward-deployed engineers: client work that survives
failures, waits for humans, and keeps receipts. Source lives in git — your
agent drafts it, tests gate it, you approve. One folder per client, extractable
to dedicated infra when they grow. Your own automations run free on the same
spine.

The repo is **not** the runtime. It is the **spine**.

**Spine** = the client contract, source of truth, gates and evals.

**Engine (per client)** — recorded in `clients/<client>/client.yaml`:

| Choice | Gets |
| --- | --- |
| **Executor** — default | most automation work; needs nothing beside itself |
| **dagnats** — exception | typed, audit-friendly, **no agent-written code at runtime** |
| **Windmill** — exception | a form/dashboard/app someone else operates; step replay |
| **Dagu** — level 2 | script-shaped jobs only (backup, rsync, SSH) |

**Layers** sit around the engine and never become a second orchestrator:

- **Nango** — credentials and agent tools (*only when the credential must live in
  a broker separate from execution*; the default engine holds its own accounts)
- **LLM gateway** — model calls
- **Retrieval** — documents (the fallback knowledge provider, `knowledge: retrieval`)
- **Knowledge companion** — opt-in per client (`knowledge: foundry`; default
  `none`, never an engine): route-then-read for documents, Helix Foundry
  read-only appliance for cross-source/ontology Q&A on a dedicated host
  (`docs/knowledge.md`, `knowledge.json`, `scripts/knowledge-pick.sh`)
- **Metrics semantics** — optional per client (`docs/cube.md`): Cube Core
  headless semantic layer over a SQL source when 2+ consumers share governed
  metrics; model in `clients/<client>/semantic/`, read-only DB role, thin
  adapter for `metrics.yaml`; not an engine and not knowledge/RAG

## The stack at a glance

| Layer | What it is | What it serves | Where it runs |
|---|---|---|---|
| **Spine** (this repo) | `clients/<client>/`, `client.yaml`, fieldbook, `env/` + age, evals, gates | source of truth, tenancy, review, rollback | git — public template / private ops |
| **Executor** — default engine | TypeScript apps under `automation/executor/apps/`: tools, durable workflows (`step.do` + retries), cron, webhooks, per-tool approvals, own accounts, own SQLite; one MCP endpoint per host | most client work; nothing else to operate | one container with an embedded database; Cloud or self-host |
| **Windmill** — exception engine | flows under `automation/windmill/`, Go script nodes, UI/forms, step-level replay | a form/dashboard an operator who is not you uses; step-level replay of a pipeline | one instance, one workspace per client |
| **dagnats** — exception engine | Go worker + 12 generic tasks + embedded NATS JetStream, `go test` gate | typed contracts, native approvals, no arbitrary code, one binary, Apache-2.0 | one binary; shared or dedicated |
| **Dagu** — level 2 | YAML DAGs over commands the client already has | recurrent script/SSH/Docker/backup jobs | separate binary, no DB; source under `automation/dagu/`, deployed to a dags dir |
| **Nango** — credential/tool layer, opt-in | OAuth store, HTTP proxy, Agent Sessions (MCP) | SaaS auth without raw tokens when the credential must live **outside** the execution runtime: several agents on one connection, a policy ceiling enforced outside it, or a non-Executor engine | Node + Postgres; **one instance per client** by default, Cloud or a shared pilot broker on request (`docs/access-plane.md`). Never scaffolded: a default-engine client has no broker layer |
| **LLM gateway** | OpenAI-compatible endpoint behind `llm.complete` | one auditable model-call surface, per-client keys/cost | per deployment profile |
| **Genkit** — optional capability, not an engine | bounded, human-watched agent loop in a Go service (`cmd/<client>-agent`) | review/rewrite, triage with read-only tools, extraction with a critic; goai is still the only model path | scaffolded per client (`scripts/new-agent-service.sh`), in front of its engine |
| **Retrieval** — per-client capability | long context, or Go + [Bleve](https://github.com/blevesearch/bleve): index ~256-512-token chunks (the routing unit), **read their parent section (the reading unit)** under hard token/candidate caps (`docs/retrieval.md`). **PageIndex** (tree index + LLM traversal, MIT) is an eval-gated alternative for long hierarchical documents needing multi-hop/ exact page traceability. | answering from documents; a calibrated cutoff refuses rather than filling the prompt with noise | alongside the client's engine |
| **Knowledge companion** — opt-in capability, not an engine | **Helix Foundry** (`knowledge: foundry`, Apache-2.0, 0.1.x): inbound sync, ontology agent, graph load, Explorer/Analyst with citations, MCP, RBAC; 6+ services incl. MySQL + HelixDB + object store | cross-source/ontology Q&A with citations, or a client team exploring data itself; read-only, on `runtime: dedicated` (client-hosted for `sensitive`) | beside the client's engine, never as the engine (`docs/knowledge.md`); **OpenFoundry** (Shamdon fork) rejected |
| **Metrics semantics** — optional, not installed | **Cube Core** (headless semantic layer, Apache-2.0 default): metrics/dimensions/joins/access rules in git, SQL/REST/GraphQL, Cube Store pre-aggregation; API + refresh worker + Cube Store | governed metrics shared across BI, apps and agents from one SQL source; read-only role; adapter for `metrics-report.py`; sensitive in client perimeter | beside the engine only on trigger (`docs/cube.md`); never default; MCP/model editing not exposed to agents |
| **Local inference** — optional, eval-gated | Ollama/vLLM (1-3B query rewrite) + ONNX reranker (MiniLM/BGE) | semantic expansion/reranking without sending content to a third party | shared service on the internal network; one per environment |
| **Evals** | promptfoo + `select-cases.py` / `windmill-job-to-run.py` | quality gate before and after a change | local / CI |
| **Sandbox** | `scripts/sandbox-run.sh` | one-off scripts, zero residue | local Docker |

**One execution engine per client.** Nango, the gateway, retrieval and the
knowledge companion are layers: they sit in front of the engine, they do not
replace it. Running two engines for one client is a test failure
(`TestClientManifests`). Credentials stopped being one of those layers by
default — the default engine holds its own accounts, and a broker is an explicit
choice (`engines.json` → `credential_layers`). One knowledge provider per client
(`knowledge:` default `none`; `foundry` requires `runtime: dedicated`, and for
`data_class: sensitive` requires `infra: client`) — `knowledge.json`,
`docs/knowledge.md`.

## Related tooling (evaluated, not installed)

Every one of these is a **layer or an alternative** for a slot this stack
already fills. They are listed so a future decision starts from facts instead
of from a README claiming "open source". Full comparison, licences and
triggers: `docs/tooling.md`.

| Tool | What it does | When it would enter | Today |
| --- | --- | --- | --- |
| **Corsair** | Apache-2.0 credential broker: ~300 provider plugins, REST + MCP, per-tool approvals, multi-tenant | If Nango's Elastic-2.0 terms block a use and a Node sidecar is acceptable | Not installed — same role as Nango |
| **ACI.dev** | Apache-2.0 tool-calling platform: 600+ tools, per-user OAuth, natural-language permission boundaries, tool-use logs, unified MCP server + portal | When the access plane wants a ready tool catalog and MCP surface, and a Python service is acceptable | Not installed — a P3 adapter candidate, not a recipe proxy |
| **agentgateway** | MCP/A2A data plane: CEL policy, credential injection on egress (CB4A model A), guardrails | When *we* host MCP servers and need per-call policy plus injection | Not installed — no MCP traffic to police |
| **Helix Foundry** | Apache-2.0 knowledge appliance: ~38 source connectors, ontology agent, graph load, Explorer/Analyst with citations, MCP, RBAC; 6+ services (MySQL, HelixDB, object store) | Cross-source/ontology Q&A or a client team exploring data; dedicated host or client-hosted; read-only; never default | Not installed — opt-in companion (`knowledge: foundry`, `docs/knowledge.md`) |
| **OpenFoundry** (Shamdon fork) | AGPL-3.0-only Go+React monorepo: 42 microservices, Kubernetes/Helm/ArgoCD; README points at a 404 repo; last commit 2026-05-13 | Reference only / upstream watch; never a dependency | Not installed — stale fork (`docs/knowledge.md`) |
| **Cube Core** | Headless metrics semantic layer over a client's SQL source (SQL/REST/GraphQL, Cube Store cache; self-host API + worker + store) | When 2+ consumers share governed SQL metrics or many dimensions need one reviewed definition; model in git, read-only DB role, adapter to `metrics-report.py` | Not installed — opt-in architecture (`docs/cube.md`); MCP/model-edit tools stay off |
| **Bifrost** | LLM gateway: provider unification, failover, semantic cache, virtual keys and budgets | When the LLM key is **ours** (resale/budget per end user) or failover has an SLA | Not installed — the client owns their key, GoAI is the only model path |
| **OpenBao** | Secrets service: KV, dynamic DB credentials, PKI, audit devices | 3+ operators on client secrets, a regulated client demanding an access audit trail, or an agent gateway's vault | Not installed — age covers at-rest encryption with no service to unseal |

## Access plane (client agents calling tools)

Automations are one product; letting the client's own agents call the same
authenticated tools is another. It is a third plane — not control, not
execution — and it lives in `access:` in `client.yaml` plus a ceiling in
`catalog/policy.yaml`.

- **Policy in git** and reviewed; **connections and grants in the broker**, so
  connecting an app that is already allowed needs no PR.
- `go test ./clients/` refuses:
  - a write with no approval;
  - a `sensitive` client off the client-hosted plane;
  - a `cloud` plane on our account;
  - a provider used but not declared;
  - an `identity` left unstated.
- One broker per client is the default (`NANGO_CLIENT_ID`); `--shared` is a
  `data_class: normal` pilot.
- `identity: org` is the recommendation — one refresh chain, one revocation
  row; `per-user` is a compliance choice, not an upgrade.
- P2-B ships as `cmd/access-plane` (grant/list/revoke/audit) over the Nango
  adapter and the grant manager.

Design and phases: `docs/access-plane.md`.


## Decision tree

Canonical tree, the interview protocol (read first, ≤3 branch-flipping
questions, every one carrying a recommendation, the answer recorded) and the
defaults table: `skills/turvez/references/decision-tree.md`. Full rationale:
`docs/client-spine.md`, `docs/script-execution.md`,
`docs/deployment-profiles.md`, `docs/retrieval.md`, `docs/genkit.md`.

Rendered on GitHub; the text form for terminals, diffs and agents is the
canonical tree (`skills/turvez/references/decision-tree.md`).

```mermaid
flowchart TD
    ASK{"The ask"}
    ASK --> Q0{"Q0. Which repo?"}
    Q0 -->|"go.mod only"| TPL["public template<br/>no real clients"]
    Q0 -->|"TURVEZ_PIN"| OPS["private ops repo<br/>real clients"]

    OPS --> Q1{"Q1. Which engine?"}
    Q1 -->|"nothing rules it out"| EX["Executor — default<br/>TS apps · own accounts<br/>1 container · no broker"]
    Q1 -->|"contract forbids agent-written<br/>code at runtime · typed tasks"| DG["dagnats — exception<br/>worker + 12 tasks · go test"]
    Q1 -->|"a form/dashboard someone<br/>else operates · step replay"| WM["Windmill — exception<br/>UI/forms · replay · Go nodes"]
    Q1 -->|"recurrent shell job"| DU["Dagu — level 2<br/>not integrated"]

    OPS --> Q15{"Q1.5. Agent loop with tools?"}
    Q15 -->|"a human waits"| GK["Genkit capability<br/>not an engine · scaffold + gate"]
    Q15 -->|"nobody waits · restarts matter"| RC["recipe or platform decision"]
    GK --> TAIL["durable tail → a run in the client's engine"]
    RC --> TAIL

    OPS --> Q17{"Q1.7. Data only on a page?"}
    Q17 -->|"read — HTTP, no browser"| RD["markdown / llms.txt<br/>level 1 → Windmill Go node"]
    Q17 -->|"app · no page worth scripting"| CAP["mitmproxy → HAR<br/>endpoint? → http.request · else next"]
    Q17 -->|"flow — record once"| FL["direct HTTP tier answers →<br/>it is an API: http.request / Go node"]
    Q17 -->|"neither works"| BR["browser stays<br/>Windmill Go node · never a dagnats recipe"]
    Q17 -->|"no HTTP to replay at all"| NA["not an automation<br/>name the reason · docs/traffic-capture.md"]
    CAP --> RD
    CAP --> FL

    OPS --> Q2{"Q2. Where does it run?"}
    Q2 -->|"default"| SH["shared<br/>folder + name prefix + env"]
    Q2 -->|"regulation · client infra ·<br/>noisy neighbour · upgrade window"| DH["dedicated host<br/>runtime: dedicated + target.host"]

    OPS --> Q08{"Q0.8. Answer from data?"}
    Q08 -->|"system of record"| NG["call it via Nango<br/>never index a stale copy"]
    Q08 -->|"a few pages"| LC["CAG: long context,<br/>precomputed cache"]
    Q08 -->|"documents"| RR["route-then-read<br/>index chunks · read the parent"]

    OPS --> Q4{"Q4. One-off script?"}
    Q4 -->|"yes"| SAND["sandbox-run.sh<br/>zero residue"]
    Q4 -->|"recurs"| DU

    OPS --> Q16{"Q1.6. New library?"}
    Q16 -->|"stdlib → go.mod → approved capability"| USE["use it"]
    Q16 -->|"none fit"| NEW["propose · confirm · pin"]
```

**Hard defaults** — the facts that settle most asks, and the only row an
interview changes:

- One **execution engine** per client; `client.yaml` wins once it exists. Never
  two engines. Credentials are a separate layer, not one of the two. One
  **knowledge provider** (`knowledge:` default `none`; `retrieval` fallback;
  `foundry` only on a dedicated host, read-only, never an engine). Cube Core
  metrics semantics is opt-in on trigger only (`docs/cube.md`).
- Executor unless a contract criterion says otherwise: dagnats when the contract
  forbids agent-written code at runtime, Windmill when someone else operates a
  form or dashboard, Dagu when it is a recurrent shell job. A credential broker
  is added only when the credential must live outside the runtime.
- Shared host and profile B (managed) unless regulation, client-owned infra, a
  noisy neighbour or a per-client upgrade window says dedicated.
- Call a system of record at the source; for documents, index chunks and read
  the parent, under a hard token budget with a calibrated refusal — vectors only
  behind an eval.
- Genkit only when a human watches the loop; the durable result becomes a run in
  the client's engine.
- A page with no API: `agent-browser read`, then `flow` to find the endpoint; a
  browser only in an engine node that can run it (Windmill Go node, Executor
  app), never a dagnats recipe (`docs/browser.md`).
  An **app** with no page worth scripting: capture the traffic once (mitmproxy →
  HAR) to answer "is there an endpoint?" — then either `http.request` or the
  browser stays. When there is no HTTP to replay, that is **not an automation**, and
  the deep path (REA / Frida / Ghidra / binwalk) is refused with a reason
  (`docs/traffic-capture.md`).
- A new library goes stdlib → `go.mod` → approved capability → propose and
  confirm; then `go.mod` pins and Dependabot keeps it current.

## Repo structures

### Template repo (public)

```text
cmd/worker/                 dagnats worker binary (engine-specific)
internal/handlers/          the 12 stable tasks
internal/secret/            env + age loader
internal/opshttp/           human-approval shim
clients/_template/          skeleton: client.yaml, FIELDBOOK, recipes, evals
clients/executor-example/   worked example, DEFAULT engine (executor)
clients/example-client/     worked example, exception path (dagnats + recipes)
clients/ops/                platform automations (DLQ watchdog)
clients/personal/           your own namespace
env/<client>.env.example    secret NAMES (committed)
secrets/<client>/           age recipients + ciphertext
engines.json                engine catalogue; "default": "executor"
scripts/                    scaffolds, gates, extraction, evals
docs/ skills/               references; the skill is the agent entry point
```

The template keeps only `_template/`, `executor-example/`, `example-client/`, `ops/`, `personal/`.
A real client name fails `TestNoRealClientsInTemplate` and must move to the ops
repo (`docs/ops-repo.md`).

### Ops repo (private, `turvez-ops`)

```text
TURVEZ_PIN                  pins the template release (tag, not a branch)
clients/<client>/           real clients, one folder each
env/<client>.env.example    names only; values in .env (gitignored) or age
secrets/<client>/           age recipients and env.age
workflows/                  legacy phase-1 layout, read-only during migration
```

Validate from the template checkout:

```bash
OPS=$PWD; cd $TURVEZ_CHECKOUT && WORKFLOWS_DIR=$OPS/clients go test ./clients/
```

### Per client (engine-agnostic)

```text
clients/<client>/
  client.yaml               engine: executor|dagnats|windmill|dagu
                            runtime: shared|dedicated, target, data_class, owner
  README.md                 fieldbook: context, contacts, systems, triggers, runbook
  automation/<engine>/      the active source; exactly one engine directory
  evals/                    promptfoo config, cases, labels
```

The engine changes the source directory and the deploy command, not the folder
shape, the fieldbook, the evals or the tenancy rules.

## Clients and scales

**Client kinds.** `example-client/` is the worked fixture; `ops/` holds platform
automations; `personal/` is your own namespace with you as approver; real
clients live only in `turvez-ops`. All four follow the same pipeline and gates.

**Shared → dedicated.** Isolation is a deployment profile, not a repo fork and
not an engine change. Only `runtime` and `target` change; source, evals and the
secrets schema stay. `scripts/verify-isolation.sh` reads the manifest and fails
a `dedicated` client with no `target.host`; `scripts/extract-client.py` prints
the cutover plan (definitions from git, triggers to disable, commands and
rollback). Procedure: `docs/isolating-a-client.md`.

**Tenancy stages** (`docs/tenancy-evolution.md`):

1. Single server: folder + name prefix + env per client (default).
2. Logical multi-tenant: prefix-checked registration, optional per-client
   approval tokens.
3. Physical: copy the folder + env to a new host, re-register, repoint
   webhooks, disable on the old one.

**Deployment profiles** (`docs/deployment-profiles.md`):

| | A. Embedded | B. Managed (SMB default) | C. Multi-tenant |
|---|---|---|---|
| Runs on | client's server | your server, one stack per client | your server, one stack for many |
| Boundary | data stays with client | crosses to you — needs DPA | crosses; tenant isolation required |
| Gateway | only if 2+ callers | one, virtual key per client | required, per-tenant limits |
| Windmill cost | Postgres + workers in their infra | one workspace per client | one instance, workspace per tenant |
| dagnats cost | one binary + container | one stack per client | one stack, tenant-scoped names |

**Solo → team.** Append an operator's age public key to
`secrets/<client>/.recipients`; they decrypt only their clients. Move to `sops`
when per-client recipients become routine, not before (`docs/secrets.md`).

## Who this is for

A solo operator or a small company automating its own work is a first-class
case, not a degraded one — the spine, the gates and the replay are the same.
What changes is who approves.

| Case | What you need | What you get | Cost you keep |
|---|---|---|---|
| **You autonomous** — `clients/personal/` | the default engine alone (one container, no broker) | apps in git, approvals addressed to you | you are the approver; `catalog/policy.yaml` is one file |
| **Solo + 1-2 clientes** | + `env/<client>.env`, one workspace per client | per-client secrets, isolation by folder and name prefix | a Nango client id per client; a real secret store |
| **Consultoria, 5-20 automações** | + a dedicated host (`runtime: dedicated`) | `scripts/extract-client.py` cutover, per-client recipients | someone on call for the 3am failure |
| **Empresa pequena, 1 dono** | profile A/B from `docs/deployment-profiles.md` | data stays with you, or crosses under a DPA | the same gate discipline: no gate, no merge |

What is **not** free, and the README will not pretend otherwise: NATS (embedded in
the dagnats binary, but a real dependency for `run`/`trigger`), one secret store
(`~/.secrets/*.env` or age), a place to keep runs (Postgres for Windmill), and **a
human who approves**. The gates exist because those four fail on their own: an
agent that can register its own workflows is an agent nobody reviews.

If you have none of that and want one script to run once, this is the wrong repo —
`docs/script-execution.md` (level 1) says so before the quickstart does.

## Quickstart

```bash
# 0. Skill (agent entry point)
npx skills add calionauta/turvez --skill turvez -g

# 0b. Local hooks (pre-commit recipe scan + commit-msg Conventional Commits).
# `.git/hooks/` is not versioned: a fresh clone has NO hook until you run this.
./scripts/install-hooks.sh

# 1. Prereqs and env templates
./scripts/setup.sh
./scripts/setup.sh --init personal

# 2. Create a client in the ops repo (never in the public template)
./scripts/new-ops-repo.sh ../turvez-ops
TURVEZ_OPS_DIR=../turvez-ops ./scripts/new-client.sh acme              # executor (default)
TURVEZ_OPS_DIR=../turvez-ops ./scripts/new-client.sh acme --engine=dagnats

# 3a. Windmill path (exception) — gates run from the template, against the ops repo
TURVEZ_OPS_DIR=../turvez-ops ./scripts/check-windmill.sh
TURVEZ_OPS_DIR=../turvez-ops ./scripts/lint-scripts.sh   # compiles Go nodes
wmill flow preview ../turvez-ops/clients/acme/automation/windmill/<flow>
wmill flow push ../turvez-ops/clients/acme/automation/windmill/<flow> "f/acme/<flow>"

# 3b. dagnats path (exception)
make up                              # dagnats :4222/:8080 + worker
make register                        # example recipes
make smoke

# 4. Gates
make validate
go test ./...
```

Console: `http://127.0.0.1:${DAGNATS_HTTP_PORT:-8080}/console/` (basic auth,
`DAGNATS_CONSOLE_PASSWORD`). Evals: `make eval-client CLIENT=<id> …`; UI
`:15500`. Full walkthrough with traps: `docs/first-run.md`.

## Operator loop

1. **Direct first.** Read the client's fieldbook and `client.yaml`; decide the
   engine, runtime and level (`docs/script-execution.md`). A new client starts
   on Windmill unless a criterion says otherwise.
2. **Build in the client's engine.** Windmill: Go script nodes + `flow.yaml`
   under `automation/windmill/` (`docs/language-policy.md`). dagnats: a JSON
   recipe over the 12 tasks under `automation/dagnats/`. Dagu: level 2 only.
3. **Validate locally.** `make validate` + `go test ./...`; Windmill also
   `./scripts/check-windmill.sh` and `./scripts/lint-scripts.sh`.
4. **Deploy with confirmation.** dagnats: propose `register`, wait. Windmill:
   `wmill flow preview`, then push one flow; never `wmill sync push`.
5. **Observe and evaluate.** `on_failure` → notify, `ops/dlq-watchdog`,
   external `GET /health`; then generate cases and run the eval loop.

## Examples

| Example | Engine | Flow |
|---|---|---|
| `new-client.sh` executor scaffold | executor (default) | one app: `index.ts` + `package.json` + tools + migrations + a skill |
| `new-client.sh` Windmill scaffold | Windmill | `example-flow` with a Go node (`func main() (interface{}, error)`) |
| `hubspot-lead-to-slack` | dagnats | webhook → Nango proxy → transform → Slack |
| `invoice-paid-route` | dagnats | fetch → transform → `skip_if` VIP/standard split |
| `nightly-sync` | dagnats | embedded cron, static first step |
| `approval-refund` | dagnats | native `approval` gate (48h) → refund POST → receipt |
| `personal` ping app | executor | no-op smoke for your namespace (default engine) |

Human approval from Slack/email: point the button at the ops shim
(`internal/opshttp`, `OPS_HTTP_ADDR=127.0.0.1:8090`):

```bash
curl -X POST localhost:8090/ops/approvals/<run-id> \
  -H "Authorization: Bearer $OPS_APPROVAL_TOKEN" -d '{"approved":true}'
```

## Docs

**The index is `docs/README.md`** — one row per doc: what it is for, when to
read it, and the gate that keeps it honest. Start there; this list is the same
set in reading order. `llms.txt` is the same set ordered by **task** for an
agent, and `turvez docs` prints the index as data.

- `docs/client-spine.md` — the spine: one repo, per-client engine, shared/dedicated, migrations
- `docs/deployment-profiles.md` — A embedded / B managed / C multi-tenant, gateway placement, engine cost
- `docs/script-execution.md` — where to execute: recipe vs sandbox vs Dagu vs Windmill + platform comparison
- `docs/workflows.md` — Mermaid diagrams: repo choice, automation, eval loop, formats
- `docs/eval-strategies.md` — how to choose and run each eval method (deterministic, reference, production sampling, logs-only, curated, synthetic, LLM-as-judge, human); sampling mix; judge calibration; instructions for LLMs and humans
- `docs/first-run.md` — verified install → client → run → observe → eval, with traps
- `docs/writing-recipes.md` — recipe anatomy, engine-vs-handler table, what the engine allows, v0.0.32 traps
- `docs/handlers-reference.md` — task inputs/outputs, metadata keys
- `docs/browser.md` — data that only exists on a page with no API: `read` → `flow` → a browser in a Windmill Go node
- `docs/traffic-capture.md` — an **app**, not a page: `mitmdump` → HAR as a discovery probe, and why the deep path (REA / Frida / Ghidra / binwalk) has no home here
- `docs/language-policy.md` — **Go script nodes**; TS/Python only for a dispatch-only WAC orchestrator
- `docs/nango.md` — credential layer: OAuth proxy, naming/enforcement, Agent Sessions (MCP)
- `docs/access-plane.md` — the third plane: client agents calling authenticated tools, policy vs state, where the broker runs, invariants, phases
- `docs/tooling.md` — when each layer enters (Nango, Corsair, ACI, agentgateway, Helix Foundry, OpenFoundry, Cube Core, Bifrost, OpenBao, Agent Substrate) and when it would be weight
- `docs/knowledge.md` — one knowledge provider per client: route-then-read fallback vs opt-in Helix Foundry companion; install/runbook, read-only boundary, integration contract, rejected OpenFoundry
- `docs/cube.md` — optional metrics semantic layer: Cube Core architecture for shared SQL metrics, read-only boundary, model in git and `metrics-report.py` GET-to-Cube adapter; not default
- `docs/cloud-remotes.md` — `scripts/connect-remotes.sh`: record Windmill and Nango cloud/self-hosted endpoints (prompts, validates, never prints a secret)
- `docs/retrieval.md` — documents vs systems of record; route-then-read; hard token/candidate caps; calibrated refusal; eval gate
- `docs/genkit.md` — agent-loop capability (not an engine): a bounded Genkit flow in the request, goai as the only model path, Nango for tools, durable tail as a run; scaffold `scripts/new-agent-service.sh`, compile gate `scripts/check-agent-template.sh`
- `skills/turvez/references/decision-tree.md` — the canonical tree, the interview protocol and the defaults table
- `docs/secrets.md` — per-client age encryption, JIT runtime
- `docs/alerting.md` — `on_failure`, DLQ watchdog, external uptime probe
- `docs/tenancy-evolution.md` — stages 1→3 without redesign
- `docs/isolating-a-client.md` — extract one client to its own host
- `docs/ops-repo.md` — template (public) vs ops (private) split, lifecycle
- `docs/migrate-to-windmill.md` — step mapping + `scripts/convert-to-windmill.py`
- `docs/sandbox-policy.md` — when a sandbox is needed (usually not)
- `docs/observability.md` — what is stored, prompt persistence, retention
- `docs/agent-tools.md` — exact CLI/API for an authoring agent
- `cmd/turvez` — the read-only router: `turvez investigate "<ask>"` → branch, docs and gate; `turvez read <doc>`; `turvez context <client>`; `turvez check`; `turvez docs`. It cannot register, run or approve anything
- `clients/_template/FIELDBOOK.md` — per-client fieldbook template
- `skills/turvez/SKILL.md` — the automate-anything skill (direct → confirm → build)
- `ARCHITECTURE.md` — diagrams, components, data flow, decisions
- `AGENTS.md` — normative agent rules; `llms.txt` — task index

## Conventions

- Automation code = the engine's source in git. dagnats: JSON recipes over the
  12 tasks. Windmill: `flow.yaml` + Go script nodes. New Go handler = last
  resort + tests + human review; no arbitrary script execution from JSON.
- Script nodes are **Go** in both engines. TypeScript/Python only for a
  Windmill WAC orchestrator that dispatches to Go scripts (`docs/language-policy.md`,
  gate `./scripts/lint-scripts.sh`).
- Secrets by name in JSON. Provider OAuth/API keys live in **Nango** as a
  connection (`"auth_secret": "NANGO_SECRET_KEY"`, `docs/nango.md`); our own
  plumbing stays in env/age. Values never in JSON or the repo.
- Durations in dagnats JSON are integer nanoseconds (`30000000000` = 30s) or Go
  duration strings (`"30s"`).
- Secrets are age-encrypted from day one (`secrets/<client>/env.age`,
  `scripts/edit-secrets.sh`); plain `.env` files are local scratch only.
- Local hooks (pre-commit recipe scan + commit-msg Conventional Commits):
  `./scripts/install-hooks.sh`.
- Conventional Commits → release-please → tag + changelog. Ops repos pin
  `TURVEZ_REF=vX.Y.Z`, not a moving branch.
- Pre-1.0 by policy: 1.0.0 requires an explicit human decision; the version
  guard fails CI if the manifest crosses 1.0.0.
