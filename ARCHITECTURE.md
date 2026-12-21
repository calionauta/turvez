# Architecture

Status: accepted (2026-11-14), revised (2026-12-10): the default engine moved
from Windmill to Executor and the credential broker stopped being implied by the
scaffold. The earlier decision is **superseded by** "Executor by default" under
Decisions, not rewritten — a reversal stays visible instead of disappearing into
the current text.

Turvez is a **spine** plus **four declared engines** — Executor (default),
dagnats and Windmill (exceptions) and Dagu (level 2 only) — plus **layers**. The
spine owns the contract and the source of truth; the engine runs the work; the
layers add credentials, models, retrieval and an opt-in knowledge companion
without becoming a second orchestrator.

```
                    ┌──────────────────────────────────────────────┐
   git (source of   │ SPINE — this repo                            │
    truth, review)  │ clients/<client>/client.yaml  engine+runtime │
                    │ README.md fieldbook · evals/ · env/ + age    │
                    │ gates: go test · make validate · lint-scripts│
                    └───────────────┬───────────────┬──────────────┘
                                    │               │
                   engine: executor │               │ engine: dagnats
                                    ▼               ▼
              ┌─────────────────────────┐   ┌──────────────────────────┐
              │ Executor (default)      │   │ dagnats (exception)      │
              │ one container; TypeScript│   │ embedded NATS JetStream  │
              │ apps: tools/workflows;  │   │ + HTTP API + console     │
              │ durable step.do; 1 MCP; │   │ 12 Go tasks; one binary  │
              │ approvals; own accounts │   │ native approval/sleep    │
              └───────────┬─────────────┘   └────────────┬─────────────┘
                          │                              │
                          └──────────────┬───────────────┘
                                         │
          ┌──────────────────────────────┼──────────────────────────────┐
          ▼                              ▼                              ▼
 ┌─────────────────┐          ┌──────────────────┐          ┌─────────────────┐
 │ Accounts +      │          │ LLM gateway      │          │ Retrieval       │
 │ broker (opt-in) │          │ llm.complete →   │          │ CAG (static) or │
 │ engine accounts;│          │ one auditable    │          │ Go + Bleve      │
 │ Nango when a    │          │ model surface    │          │ (per client);   │
 │ broker is chosen│          │                  │          │ foundry opt-in  │
 └────────┬────────┘          └────────┬─────────┘          └────────┬────────┘
          ▼                            ▼                             ▼
   external SaaS              provider / gateway            client documents
```

Dagu (level 2) shares no runtime with the others: a separate GPLv3 binary over
YAML DAGs, never a second orchestrator beside a client's own engine source.

Deployment is orthogonal: profiles A (embedded), B (managed, the SMB default)
and C (multi-tenant), and `runtime: shared|dedicated` per client
(`docs/deployment-profiles.md`). The engine choice and the deployment profile
never change the repo shape.

## Components

- **Spine** — `clients/<client>/` holds `client.yaml` (engine, runtime, target,
  data class, owner), the fieldbook, `automation/<engine>/` and `evals/`.
  `clients/recipes_test.go` enforces the manifest, one-engine rule, tenancy,
  fieldbooks, jq expressions and the secrets guard. `scripts/validate.sh` runs
  every engine gate that has source in the checkout.
- **Executor — default engine** (`engines.json` → `"default": "executor"`).
  One container with an embedded database, no Postgres and no broker: an app is
  a **TypeScript program** that holds its own accounts, and the runtime attaches
  the credential at call time so the agent never sees it. Surfaces per app:
  tools (query/mutation), durable workflows (`step.do` with its own retries and
  checkpoints), `appCron`/`userCron` schedules, webhooks, per-tool approvals,
  and its own SQLite through `migrations/*.sql`. One MCP endpoint per host. The
  entry point is `index.ts`; business rules live in `domain/`, which must not
  import `apps` — that is the portable layer and the gate enforces it. Source in
  `clients/<client>/automation/executor/apps/<app>/`; one app = one deploy = one
  rollback. Gates `scripts/check-executor.sh` +
  `scripts/test-check-executor.sh`. Detail: `skills/turvez/references/executor.md`.
- **Windmill — exception engine.** Chosen when someone other than us operates a
  form/dashboard, or step-level replay is a requirement. One instance with a
  workspace per client. The graph is `flow.yaml`; the work is **Go script
  nodes** (`func main(...) (interface{}, error)`), so the compiler checks the
  contract and Windmill derives the input schema/UI. TypeScript/Python is legal
  only for a dispatch-only WAC orchestrator (`docs/language-policy.md`). Costs
  Postgres + workers; AGPL core, EE for SSO/audit/PR gates. Deploy one flow at a
  time — never `wmill sync push`.
- **dagnats — exception engine** (pinned `v0.0.32`). One binary: embedded NATS
  JetStream + engine + HTTP API + console. The worker (`cmd/worker`) registers
  twelve generic Go tasks and **pulls**; it is stateless and horizontally
  repeatable. Recipes are JSON in `clients/<client>/automation/dagnats/`.
  Chosen when the contract **forbids code an agent wrote from running at
  runtime**, or requires a closed typed task set proven before a run. AGPL,
  "avoid Postgres" and "one binary instead of two" no longer decide: the default
  is MIT, one container, embedded database.
- **Dagu — level 2 only.** A separate GPLv3 binary that runs YAML DAGs over
  commands the client already has (SSH, backup, deploy). When it is the
  client's engine, the source is `automation/dagu/*.yaml` and the dags dir is
  the deployment target; ad-hoc jobs can also live outside the repo. Never a
  second orchestrator for a client with dagnats/Windmill source.
- **Nango — credential and tool layer, opt-in.** Not scaffolded for a new
  client: the default engine holds its own accounts. Added when the credential
  must live outside the runtime (several agents on one connection, a ceiling
  enforced outside it, `data_class: sensitive`). OAuth/token store plus an HTTP proxy;
  scripts and recipes call `${NANGO_HOST}/proxy/...` with `Connection-Id: <client>`
  and `Provider-Config-Key: <provider>`, so no raw token reaches git, Windmill
  or the run. Agent Sessions add a per-session MCP server (`mcp_url` +
  `session_token`) with a scoped toolset; that is for an agent choosing tools,
  not for a deterministic recipe. `docs/nango.md`, `docs/retrieval.md`.
- **Access plane — the client's own agents calling tools.** A third plane beside
  control (git) and execution (the engine): it has per-request identity and the
  credential belongs to the client. Declared in `client.yaml` as `access:`
  (plane, surface, identity) and capped by `catalog/policy.yaml` — policy in git,
  connections and grants in the broker, so connecting an allowed app needs no
  PR and revoking is a row delete. `internal/access` owns the rules
  (write⇒approval, sensitive⇒client-hosted, cloud⇒the client's account, provider
  used⇒declared, one legal tool name); `clients/access_test.go` enforces them,
  including a red-proof per invariant. One broker per client by default
  (`NANGO_CLIENT_ID` scopes the stack). `docs/access-plane.md`,
  `docs/tooling.md`.
- **LLM gateway.** Every model call is an `llm.complete` step with a required
  `base_url` (`LLM_BASE_URL` fallback) — never a silent direct provider. One
  surface for cost, latency and errors; per-client virtual keys per deployment
  profile. Prompt caching, when present, is the gateway's behaviour
  (`docs/retrieval.md`).
- **Genkit — optional capability, not an engine.** A bounded, human-watched
  agent loop (review/rewrite, triage with read-only tools, extraction with a
  critic) runs in a Go service (`cmd/<client>-agent`) inside one request; goai
  stays the only model path, Nango the tool layer, and anything durable is
  emitted as a run in the client's engine (`docs/genkit.md`). Scaffolded by
  `scripts/new-agent-service.sh` and compiled in CI by
  `scripts/check-agent-template.sh`. Never a second orchestrator, never an
  `engines.json` entry.
- **Retrieval.** A per-client capability, not a runtime: **route-then-read**.
  The 2026 default is lexical for identifiers and hybrid (BM25 + a small dense
  model over the same indexing units, RRF, optional cross-encoder rerank of
  units) for natural-language queries, not vectors-first. **The routing unit is
  the chunk; the reading unit is its parent section**, within a token budget —
  the LLM never reads the chunk alone. Chunking is the workaround for a small
  reader window, not the unit the answer is built from. A curated glossary expands the query
  before routing; a query rewrite is an optional step inside the hybrid route,
  not a default rung. Where a rewrite step exists at all in this runtime, keep it
  to **one cached rewrite with a fallback to the original query**, not a
  multi-rewrite fan-out.
  The funnel is bounded by a hard token budget, a candidate cap and a calibrated
  refusal threshold; the reranker scores units, never snippets. The eval gates
  the whole shape before it is used with clients. Vectors, if the eval ever
  demands them, live in Bleve itself.
  Systems of record are called at the source through Nango; documents get an
  index and an eval (`docs/retrieval.md`).
- **Evals.** `evals/` is engine-agnostic. `select-cases.py` reads dagnats runs;
  `windmill-job-to-run.py` normalizes a Windmill job into the same shape; then
  label + promptfoo. Cases are deterministic first, rubric only when necessary.
- **Sandbox.** `scripts/sandbox-run.sh` runs a one-off script in a throwaway
  container with only the repo mounted read-only. It never becomes automation.

## Data flow

### dagnats: refund with a human gate

1. `run start example-client.approval-refund '{order…}'` → `build-review`
   shapes the review object.
2. `approve` (native step, no worker) publishes `approval.requested` + token and
   waits up to 48h. The grant payload becomes the step output; reject goes to
   `on_failure: notify-rejected`.
3. `build-refund` merges `{approve, build-review}` into an `http.request`
   payload; `refund` POSTs; `build-receipt` + `notify-done` close the loop.

### Windmill: the shape of a flow

1. A schedule, webhook or manual run starts `flow.yaml` at its first step; the
   scaffold's `example-flow` is one Go node (`func main() (interface{}, error)`).
2. Each step's output is persisted per node; a failed step can be replayed from
   that node without re-running the earlier ones.
3. Production flows carry an error handler that notifies the operator; the
   external dead-man switch covers the case where the flow itself cannot run.

### Documents: question to answer (route-then-read)

1. Batch indexer (Go node/service) segments by structure and writes Bleve with
   one record per **chunk** (~256-512 tokens, 50-100 overlap): `doc_id`,
   `unit_id`, heading path, `parent_section_id`, offset, tokens, `acl`.
2. The router expands the question with the client's glossary, applies the
   `acl` filter, and returns candidate chunks (25-50, hybrid for natural
   language).
3. The reader expands each chunk to its **parent section/chapter** and fills a
   **token budget** with those units — not a fixed top-k of chunks; a parent
   that exceeds the budget is read as its subsections.
4. The prompt is built in a prior step; `llm.complete` reads the units in long
   context and answers as JSON with `citations`. Citations outside the selected
   set are rejected.
5. A 30-50 question eval gates the change; tier 0 (whole corpus) and a chunked
   baseline are what it must beat. If lexical routing misses, add vectors to
   Bleve rather than a second database.

## Decisions

- **The repo is the spine, not the runtime.** The engine is per client in
  `client.yaml`; changing it does not change the folder, the fieldbook, the
  evals or the tenancy rules.
- **Executor by default; dagnats and Windmill by exception.** Supersedes
  "Windmill by default" (accepted 2026-11-14, superseded 2026-12-10): that
  decision chose Windmill for UI, replay and non-trivial code, and those needs
  are now either covered by the default or a named exception. The default needs nothing beyond itself,
  so a fresh client installs no broker and no second service; the exceptions are
  the contract criteria in `docs/client-spine.md#choosing-the-engine`. Criteria
  that died with the move: AGPL, "avoid Postgres", "one binary instead of two" —
  the default wins all three.
- **Recipes over handlers** (dagnats). Conditionals, loops and extraction cover
  almost all client work; a new Go handler needs typed I/O, table tests and
  human review.
- **Language follows the engine, deliberately.** Go for Windmill and dagnats
  script nodes and for services; TypeScript for an Executor app, because the
  engine runs TypeScript. TS/Python in Windmill exists only for a dispatch-only
  WAC orchestrator (`docs/language-policy.md`).
- **Credentials in Nango, not in the repo.** Provider tokens are connections;
  the client slug is the connection id. `clients/credentials_test.go` enforces
  the naming and follows `WORKFLOWS_DIR` into an ops repo.
- **The credential broker is per client by default.** A shared broker is an
  explicit pilot for `data_class: normal`, never the default: concentrating
  long-lived tokens in one process makes one compromise catastrophic for every
  client (CB4A, `docs/access-plane.md` §1). `NANGO_CLIENT_ID` scopes the Compose
  project, containers, volume and label; `--shared` is opt-in.
- **Retrieval is lexical-first and reads parents.** Bleve indexes and routes
  chunks, the LLM reads their parent section/chapter; glossary before WordNet, before FastText,
  before vectors; each step needs an eval that justifies it. The funnel is
  bounded by a hard token budget, a candidate cap and a calibrated refusal —
  and "bounded" is not "immune".
- **Env + age, no vault** (solo). Process env in prod, age files for versioned
  backups; revisit with a second operator or compliance pressure.
- **Engine sleeps, not worker sleeps.** Multi-day waits are `sleep`/`approval`
  in the DAG; the `delay` handler is capped at 4h so a stuck run is loud.
- **One server, then extract.** Client identity = folder + name prefix + env.
  A dedicated host is a deployment move (`runtime: dedicated`), not a repo fork.

## Verified upstream behaviors (against the pinned dagnats source)

Recorded so upgrades re-check them: durations parse as **integer nanoseconds or
Go duration strings** (`"30s"`); `$schema` is accepted (optional); `config`
exists on map/sleep/approval steps though the JSON schema file omits it;
`aux_steps` must be set manually in JSON; `sleep`/`approval` steps take no
`task`; `map` needs exactly one array-emitting dep; trigger runs get a
TriggerEnvelope (`data` holds the payload); `WaitForSignal` ≤1h per call;
approval grant payload = step output, reject = failure path; cron schedules
default to UTC (`cron_timezone` / `cron_timezone_input_path` override it);
`output_schema`, when set, is enforced against the run output.
