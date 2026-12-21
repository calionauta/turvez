# Client spine: one repo, any engine

The repo is the **spine**, not the runtime. A client can run on dagnats, Windmill
or Dagu, on a shared instance or its own server, without changing where its
source lives. This page defines the backbone and the migration rules.

**Scope.** Repo split (template vs ops) is `docs/ops-repo.md`; tenancy and
isolation are `docs/tenancy-evolution.md` and `docs/isolating-a-client.md`.
This page only decides engine and runtime. It does not replace those documents.

## Principle

`client.yaml` is the single source of truth for **where and how** a client runs.
Everything else is engine-specific source under the same client folder. Scripts,
the skill and CI read the manifest; they never guess the engine from a path.

```yaml
# clients/acme/client.yaml
client: acme
engine: executor          # executor | dagnats | windmill | dagu
runtime: shared           # shared | dedicated
target:
  host: shared-host       # dedicated: acme.internal (ssh target)
  # windmill: base_url: https://app.windmill.dev  workspace: acme
  # dagnats: nats_url: nats://...   api_url: http://...
data_class: normal        # normal | sensitive
infra: operator           # operator | client (client perimeter)
owner: operator@example.com
knowledge: none           # none | retrieval | foundry (docs/knowledge.md)
```

## Layout

One layout, one client folder. Engine-specific source lives under `automation/`,
the eval layer is engine-agnostic under `evals/`:

```
clients/<client>/
  client.yaml                 # engine, runtime, target, data class
  README.md                   # fieldbook
  automation/{dagnats,windmill,dagu}/   # only the active engine is required
  evals/                      # promptfoo config, cases, labels
env/<client>.env.example
secrets/<client>/
```

```
clients/_template/            # skeleton (FIELDBOOK, client.yaml, cron-job, evals)
clients/example-client/       # worked example, kept in the template repo
clients/ops/                  # platform overlays (DLQ watchdog)
clients/personal/             # your own namespace
```

`clients/recipes_test.go` is the contract test. It validates the recipes, the
fieldbook and the tenancy rules of **every** client folder. It also accepts the
legacy `workflows/<client>/*.json` layout, so an ops repo can finish its own
migration on its own schedule.

The legacy layout (`workflows/<client>/*.json` + top-level `evals/<client>/`)
still validates, but it is frozen: new clients are scaffolded under `clients/`.
Migrate a checkout with `./scripts/migrate-to-clients.sh --check` and then
`--apply`.

## Choosing the engine

**Default: executor** (`engines.json` → `"default": "executor"`). It is the only
option that needs nothing beside itself: an app is a TypeScript program holding
its own accounts, durable workflows, cron, webhooks and approvals, served through
one MCP endpoint. Self-host is one container with an embedded database — no
Postgres, no broker, no EE licence, no AGPL. A new client lands there and stops.

The other four are **a catalogue, not a ladder**. Nothing must be installed to
reach them, and each is picked by a signal you can observe in the client's
contract rather than by taste. Ask these independently — they answer different
questions, and only the first one picking an engine excludes the others.

| Layer | Question (first yes decides that layer) | → |
|---|---|---|
| **Execution** | Does the contract forbid **code the agent wrote from running at runtime**, or require a closed set of typed tasks proven by `go test` before any run? | **dagnats** |
| **Execution** | Does the client need a **form, dashboard or app someone other than us operates**, or is step-level replay of a pipeline a stated requirement? | **windmill** |
| **Execution** | Is the work **script-shaped and recurrent on the host** — backup, rsync, SSH, prune — with no LLM, no approval and no UI? | **dagu** (level 2) |
| **Execution** | None of the above | **executor** (default) |
| **Credential** | Must credentials live in a **broker separate from execution** — a non-Executor engine, several agents sharing one connection, or a policy ceiling/audit enforced outside the runtime? (Executor's own accounts cover the default; `data_class: sensitive` moves the runtime to the client's perimeter.) | **nango** |
| **Knowledge** | Docs that fit no prompt, a cross-source/ontology/cited Q&A need, or a client team that explores the data itself — on a **dedicated** host? (Sensitive + foundry also needs `infra: client`.) | **retrieval** / **foundry** (one provider only; `docs/knowledge.md`) |

**Credential is a layer, never an engine.** `credential_layers` in
`engines.json` declares it so the distinction is machine-readable instead of
prose. A client whose credentials live in a broker still runs on an execution
engine; the default is deliberately absent from that list because it holds
accounts itself, which is why a fresh client needs no broker at all.

**Knowledge is a capability, never an engine.** `knowledge:` in `client.yaml`
(`knowledge.json`, default `none`) picks one provider per client: `retrieval`
(route-then-read over its documents — the fallback, `docs/retrieval.md`) or
`foundry` (Helix Foundry read-only companion for cross-source/ontology/cited
Q&A or a client team exploring; requires `runtime: dedicated`, and for
`data_class: sensitive` requires `infra: client`; never both).
`go test ./clients/` reads `knowledge.json` and enforces the provider name and
the requirement rules.

**What stopped being a criterion.** Three questions used to send a client to
dagnats and no longer do, because the default now wins on the same ground:

| Old question | Why it no longer decides |
|---|---|
| Is AGPL a problem? | The default is MIT. |
| Must the stack avoid Postgres? | The default is one container with embedded PGlite. |
| Is operating two services too heavy for the value? | The default is one container, and it is the smaller of the two. |

What survives is genuinely dagnats-only: **who is allowed to author the code that
runs.** Executor's premise is that an agent writes a short program and runs it;
dagnats' premise is that only 12 pre-registered Go handlers can ever run. A
procurement clause forbidding the first picks dagnats and nothing else can.

Ask it in that general form rather than as "is code execution banned", because
the executor is moving and the specific mechanism is not the criterion:

| Clause in the contract | Answer |
|---|---|
| "No code written by the agent may execute in production" | dagnats |
| "Every step must be a reviewed, versioned handler with typed I/O" | dagnats |
| "The runtime may not compile or evaluate code at request time" | dagnats — an app is compiled at deploy, but the agent's `execute` runs a program, and a clause phrased that way will not survive a security review of that behaviour |
| "We need to see the exact code that will run before it runs" | windmill (a flow is declared in git and reviewed) or dagnats, never executor |

The reason it must stay general: in `2.0.0-beta.80` the executor is already
narrowing this from the other side. `withApprovals` and the OpenAPI/GraphQL/MCP
routers let an app expose only *imported* tools, and an imported router has no
agent-written body. If a future version lets an app be pinned to imported tools
alone, "no agent-written code" becomes a configuration rather than an engine
choice, and **dagnats' specificity drops to the typed-task vocabulary only**. The
question above survives that shift; "does the engine run TypeScript" does not.

Record which clause you answered in `client.yaml`. A future reader needs to know
whether dagnats was chosen because of procurement or because of taste — the
second one is a bug against this document.

**Human approval is not a criterion either.** Every engine has it. The default
gates per tool (`always` / `never` / `risky`) and the dashboard shows the pending
approval; Windmill has a secret resume URL for an approver with no account — the
best of the three for a non-technical approver. Never pick an engine "because
there is an approval gate".

**Windmill is exceptional, not legacy.** It stays fully supported and tested: a
client that needs a form someone else operates has no substitute here, and the
pilot that measured the engines still credits Windmill on diagnosis and step
replay. It just stopped being where every client starts.

**dagnats is exceptional, not legacy.** Its recipes, worker, `go test` gate and
docs stay. A client that lands there is a contract decision recorded in
`client.yaml`, and the converter to Windmill still exists for a migration.

Cost of being wrong, per direction:

- **Default when the contract forbade it** → you have shipped a system that runs
  agent-written code into an environment that cannot accept one. Recoverable only
  by rewriting on dagnats, which is why the first row of the table is asked
  first and answered by the contract, not by preference.
- **dagnats when the default was fine** → you pay in debugging: step output is
  base64, no per-step replay, and every new capability is a Go handler in review.

Each client's `client.yaml` records the answer with its reason. **Do not flip the
default by accident, and do not flip it back by accident** — it is a policy fact
in `engines.json`, and `scripts/test-decisions.sh` fails when the docs, the skill
and the manifest disagree about it.

## Engine differences stay at the edges

| Concern | dagnats | Windmill | Dagu |
|---|---|---|---|
| Source | `automation/dagnats/*.json` | `automation/windmill/*.flow/` | `automation/dagu/*.yaml` |
| Deploy | `workflow register` | `wmill flow push` | dags dir + `dagu start-all` |
| Secrets | env + age | Variables/Resources per workspace | host env |
| SaaS Auth | Nango Proxy (`docs/nango.md`) | Nango Proxy (`docs/nango.md`) | Nango Proxy / host env |
| Triggers | `dagnats trigger` | schedules/webhooks | schedule YAML |
| Run history | NATS KV + events | job API/Postgres | file-based runs |
| Eval source | `run inspect --json` | job result API | run log |

`evals/` does not change. `select-cases.py` stays dagnats-only; a Windmill run
is converted into the same shape by a separate adapter,
`scripts/windmill-job-to-run.py`, so the normalizer is explicit instead of a
`--source` switch that would tempt one script to know two APIs:

```json
{"run_id":"...","workflow":"acme.<wf>","status":"failed",
 "created_at":"...","steps":[{"id":"...","status":"...","output":...}]}
```

```bash
# windmill -> normalized run -> cases
python3 scripts/windmill-job-to-run.py --job-id <id> --out run.json
python3 scripts/select-cases.py --runs run.json --out clients/acme/evals/cases
```

Promptfoo keeps reading the same cases either way.

## Migrations

- **Engine change**: keep both `automation/` directories during cutover, set
  `engine` in `client.yaml` to the new one only when parity is green, repoint
  webhooks, recreate secrets, run the eval on the same dataset, then delete the
  old directory. `docs/migrate-to-windmill.md` has the step mapping.
- **Shared → dedicated** (or back): only `runtime` and `target` change. The
  source, evals and secrets schema stay; secrets are recreated in the dedicated
  store and the deploy points at the new host. No code rewrite.
- **One engine per client**: `go test ./clients/` (TestClientManifests) reads
  every `client.yaml` and fails when a client has two engine directories, when
  the populated directory disagrees with `engine:`, when `client:` differs from
  the folder name, or when the engine is not one of the names in `engines.json`
  (`windmill`, `dagnats`, `dagu` today).
  A folder with no engine source yet is only logged: it is a draft, not a
  violation.
- **Client extraction**: a dedicated server is a deployment target, not a repo
  fork. Keep the client in the central repo; use `runtime: dedicated` and a
  target. Fork the repo only when the client requires its own governance.

## Phases

1. **Done — manifest.** `client.yaml` exists per client with `engine: dagnats`
   for everyone. Scripts read it; nothing moved.
2. **Done — engine adapter.** A Windmill client lives under `automation/windmill/`
   and `scripts/windmill-job-to-run.py` normalizes its jobs into the shape
   `select-cases.py` already reads.
3. **Done — one layout.** `workflows/<client>/` → `clients/<client>/` moved in a
   single migration (`scripts/migrate-to-clients.sh`). The test package lives in
   `clients/`; scripts, hooks, CI and docs speak one layout. `workflows/` is
   accepted for reading only, so an ops repo can migrate when it wants.
4. **Current — two product engines, Windmill default, dagnats by exception;
   Dagu level 2.** `engines.json` declares three: `dagu` exists so a
   script-shaped client has a valid `client.yaml` engine and a real scaffold
   (`automation/dagu/`), not so it can compete as a product surface. The
   engine is a per-client decision recorded in `client.yaml`; the criteria live in
   § "Choosing the engine". **Windmill is the declared default** (`engines.json`):
   an FDE consultancy wants a client to land on the mature, centralised system
   from day one. **dagnats is the exception**, chosen

   explicitly with `--engine=dagnats` and **confirmed with the operator** when the
   contract needs typed contracts, no arbitrary code, one binary, or AGPL/Postgres
   is a constraint.

   The windmill pilot (`spike`, measured against pre-decided weighted criteria)
   found Windmill materially better at **diagnosis and step replay** — exactly
   where an LLM-authored flow is most likely to be wrong — and dagnats better
   at the **pre-run test gate, footprint and licensing**. That is why both remain
   supported; the default is a starting point, not a rank order.

   **Retirement trigger (unchanged):** the dagnats runtime goes away only when
   no client uses it, in a single commit — worker, handlers, `docker-compose`
   engine services, the `register` make targets. The spine, `evals/` and the
   scripts survive. Flipping the default is not a retirement step.

Both engines are supported and a client runs exactly one. Do not run two
engines for the same client.
