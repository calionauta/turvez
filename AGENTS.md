# AGENTS.md — consultancy automation runtime (client spine; engine chosen
# per client: Executor default, dagnats/windmill exceptions, Dagu level 2)

## Repo type (Q0 — check before anything else)

- `go.mod` only = **template** (this repo, public). Real clients forbidden here
  (`go test` fails them) — they live in private `turvez-ops` (`docs/ops-repo.md`).
- `TURVEZ_PIN` only = **ops repo** (private, data-only). Validate from the
  template checkout: `OPS=$PWD; cd $TURVEZ_CHECKOUT && WORKFLOWS_DIR=$OPS/clients go test ./clients/`.
- Env: `TURVEZ_CHECKOUT` (template clone), `TURVEZ_OPS_DIR` (ops root),
  `WORKFLOWS_DIR` (override for tests/register).

## Q0.2 — "automate/integrate X for a client"

`skills/turvez/SKILL.md` → "New client, from the first message" is the loop.
The four decisions it makes, in order:

1. No `clients/<client>/` → new client: `docs/client-spine.md`, scaffold with
   `./scripts/new-client.sh <client>` **in the ops repo**, never here. The
   default engine needs nothing else — do not propose a broker, Postgres or
   Windmill unless Q0.1 fires.
2. Nobody mapped how they work (no fieldbook, no `discovery/*.processo.json`) →
   hand them the **degustia** interview in `processo` mode
   (`references/client-intake.md` §0), never discovery in this repo. Degustia
   arrives by MCP (`https://degustia-mcp.calionauta.com/mcp`), else the public
   skill, else a local checkout — `docs/distribution.md`. Absent, say so:
   `scripts/degustia-schema.py` SKIPs loudly, so never invent a `processo.json`.
3. Engine → Q0.1. Silence means `executor`; any other needs `engine_reason:`
   in `client.yaml` naming the contract clause (`go test` enforces it).
4. Before a proposal (not before a build): `references/proposal-questions.md`.
   A blocking question still open refuses the client.

## Engines (Q0.1 — before touching automation code)

- The repo is the **spine**; the engine is per client, in
  `clients/<client>/client.yaml` (`docs/client-spine.md`).
- `engine: executor` — **the default** (`engines.json`), scaffolded by
  `scripts/new-client.sh` with a working example app. A TypeScript app holding
  its own accounts, durable workflows (`step.do` + retries), cron, webhooks,
  per-tool approvals and its own SQLite; one MCP endpoint per host; self-host is
  one container with an embedded DB. Source in
  `clients/<client>/automation/executor/apps/<app>/`: `index.ts` is the entry
  point, `package.json` is required (declares the `apps` framework), one app =
  one deploy = one rollback. Gates `./scripts/check-executor.sh` +
  `./scripts/test-check-executor.sh` (proves the gate's checks fire). `domain/`
  must not import `apps` — that is the portable layer. Detail:
  `skills/turvez/references/executor.md`.
- `engine: windmill` — **exception**, chosen when someone other than us operates
  a form/dashboard or step-level replay is required. One instance, workspace per
  client, UI/forms, step-level replay, code steps. Source in
  `clients/<client>/automation/windmill/`; gate `./scripts/check-windmill.sh`.
- `engine: dagnats` — the exception path: Go worker + 12 typed handlers, one
  binary, `go test` gate. Chosen with `--engine=dagnats` when the contract
  **forbids code an agent wrote from running at runtime**, or requires a closed
  typed task set proven before a run. The old criteria — AGPL, "avoid Postgres",
  "one binary instead of two" — no longer decide: the default is MIT, one
  container, embedded database. Source in
  `clients/<client>/automation/dagnats/*.json`.
- `engine: dagu` — **level 2 only** (script-shaped recurrent jobs), declared in
  `engines.json` so `client.yaml`, the scaffold and `validate.sh` agree. It is
  not a product surface: never move an LLM/approval job there, and never run it
  beside another engine. Source in `clients/<client>/automation/dagu/*.yaml`;
  criteria in `docs/script-execution.md`.
- Default comes from `engines.json` (one place). The manifest always wins: an
  explicit `engine:` in `client.yaml` is honored. Criteria:
  `docs/client-spine.md#choosing-the-engine`.
- **Credential is a layer, not an engine** (`engines.json` → `credential_layers`).
  The default engine holds its own accounts, so a fresh client gets **no broker**.
  A broker (Nango) is added only when the credential must live outside the
  runtime: several agents on one connection, a policy ceiling enforced outside
  it, or `data_class: sensitive`. A second broker is a decision, never scaffold
  inheritance.
- `runtime: shared|dedicated` + `target.host` are read by
  `./scripts/verify-isolation.sh` and the contract test — keep them honest.
- **Genkit is a capability, not an engine.** An interactive, human-watched
  agent loop is a Genkit flow in a Go service (goai = the only model path,
  Nango = tools); anything durable becomes a run in the client's engine.
  Never add `genkit` to `engines.json` (`docs/genkit.md`). Scaffold:
  `./scripts/new-agent-service.sh <client>` (needs a Go checkout); compile
  gate `./scripts/check-agent-template.sh` (pinned Genkit, temp module, CI).
- One engine per client. Never migrate one unasked; the converter
  (`scripts/convert-to-windmill.py`) produces a skeleton, never a finished port.

## Layout

- `cmd/worker/` — single worker binary (registers handlers, pulls NATS tasks) —
  **dagnats engine only**.
- `cmd/access-plane/` — grant/list/revoke/audit for the access plane.
- `cmd/turvez/` — **read-only router** (`investigate`, `read`, `context`, `check`,
  `docs`). It has no write verb by design; `main_test.go` fails if one appears.
- `internal/handlers/` — 12 generic tasks (stable names recipes depend on).
- `internal/secret/` — env + age loader. `internal/opshttp/` — approval shim.
- `internal/access/` — access plane (the client's own agents calling tools): parses
  `access:` and the ceiling, owns the invariants (`docs/access-plane.md`).
- `clients/<client>/automation/<engine>/` — THE automation code (`executor/apps/<app>/`
  or `dagnats/*.json`). `clients/_template/` — skeletons.
- `clients/<client>/README.md` — per-client fieldbook (copy from `clients/_template/FIELDBOOK.md`).
- `clients/<client>/discovery/` — **convention by presence**: `<respondente>.processo.json`
  (one per interview), `DIVERGENCIAS.md` (2+ respondents), `decision-tree.yaml`,
  `perguntas.yaml` (proposal questions for IT/legal/leadership; a **blocking** one
  still open refuses the client). Absent folder = nothing changes.
  `skills/turvez/references/discovery.md`, `references/proposal-questions.md`.
- `clients/<client>/metrics.yaml` — service KPIs for the cycle report (not step evals).
- `env/<client>.env.example` — secret names (commit); `env/<client>.env` — values (never).
- `secrets/<client>/*.env.age` — ciphertext OK in git **in ops repos only**. `docs/` — expanded refs.
- Template keeps only `_template/ executor-example/ example-client/ ops/ personal/`
  (see `docs/ops-repo.md`). `executor-example/` is the default-engine
  fixture, `example-client/` the exception-path one.

## Rules

- Automation code = the engine's own shape: an Executor app (TypeScript) by
  default, workflow JSON for dagnats, `flow.yaml` for Windmill. New Go handler =
  last resort: only if unexpressible via recipe + generic tasks; needs typed I/O,
  env secrets, timeouts, table tests, human review. Never arbitrary script exec
  from JSON.
- Secrets by NAME in JSON (`"auth_secret": "ACME_X"`); values only in env/age.
  Provider credentials are never a value here at all: they are connected once in
  the engine's own account store (Executor dashboard) or in a broker.
- Language (`docs/language-policy.md`): Go for Windmill/dagnats script nodes and
  services; TypeScript for an Executor app, because the engine runs TypeScript —
  business rules in `domain/`, which must not import `apps`. Gates:
  `./scripts/lint-scripts.sh`, `./scripts/check-executor.sh`.
- Deployment is per layer (`deployment.executor|windmill|nango`): `cloud` or
  `self_hosted`, recorded separately, asked by `new-client.sh`. Silence is refused.
- Access plane: `access:` in `client.yaml` + ceiling in `catalog/policy.yaml`.
  Policy in git, connections/grants in the broker — connecting an allowed app
  needs no PR. One broker per client (`NANGO_CLIENT_ID`); `--shared` is a
  `data_class: normal` pilot, never the default. `identity` is explicit (`org`
  recommended; `per-user` only for per-person attribution). `go test ./clients/`
  enforces it; a Windmill client must record `target.base_url` + `workspace`.
- Client SaaS keys/OAuth: authorise in **Nango**, never paste a value.
  `./scripts/nango-connect.sh <client> --provider <slug> --link --open` prints a
  30-minute link and the exact names; `clients/credentials_test.go` enforces the
  naming (Connect UI assigns its own id — record it in
  `clients/<client>/nango/connections.json`, `docs/nango.md`).
- Tenancy: names `<client>.<wf>` (separator in `naming.json`), trigger ids `<client>-…`, webhook paths contain
  `<client>` (`ops/` reserved for platform). No shared names. Register per client.
- Alerts: every production recipe gets `on_failure` → notify; `ops/dlq-watchdog`
  covers silent DLQ buildup; external probe on `GET /health` covers total death.
  Never rely solely on the console (see `docs/alerting.md`).
- dagnats v0.0.32 traps (`docs/writing-recipes.md#dagnats-traps-verified-against-the-pinned-upstream-source`):
  `on_failure` needs `aux_steps` + no `depends_on`; `sleep`/`approval` take no
  `task`; a trigger run arrives as `{…, "data": …}` — open recipes with
  `((.data // .) | …)`. Allowed engine surfaces:
  `docs/writing-recipes.md#what-the-engine-allows-in-this-runtime`.
- Windmill: no dependency of this repo, and not a global default. Never `wmill sync
  push` (deletes remote items); push one flow at a time after `wmill flow
  preview`. Keep logic in Go/TS scripts, not in YAML expressions
  (`skills/turvez/references/windmill.md`).
- Sandbox/where-to-run: recipes need no external sandbox (`validate` + `go test`);
  one-off scripts via `scripts/sandbox-run.sh`; recurrent script-shaped jobs via
  Dagu ad-hoc, Windmill by migration (see `docs/sandbox-policy.md`, `docs/script-execution.md`).

## Commands

```bash
# every checkout, every engine
make validate            # every engine with source (executor + dagnats + windmill + dagu)
                         # + the decision-tree contract (scripts/test-decisions.sh)
./scripts/check-executor.sh   # default-engine gate: entry point, package.json,
                              #   domain/ purity, migrations
./scripts/test-check-executor.sh  # red-proof: one planted defect per check
go test ./...            # structure, tenancy, jq expressions, secrets guard
./scripts/check-windmill.sh   # windmill lint gate (no worker needed)
./scripts/test-decisions.sh   # tree ↔ artifacts: branches, engines, libs, doc links
./scripts/check-client-artifacts.sh  # discovery/*.processo.json vs degustia's schema +
                                 # decision-tree.yaml branch provenance + perguntas.yaml
                                 # open blocking questions (absent = no-op)
./scripts/metrics-report.py clients/<client>   # cycle report from metrics.yaml

# dagnats engine (exception path)
dagnats workflow validate <file> && dagnats workflow register <file>   # propose register, wait
```

Every other `dagnats` verb — `run start|status|events|output|inspect|list|cancel`,
`run signal`, `trigger create|test|list|enable|disable|delete`, `dlq`, plus the
REST surface — is in `docs/agent-tools.md`. First run and traps:
`docs/first-run.md`. Flows and formats: `docs/workflows.md`. Client deployment
model: `docs/deployment-profiles.md`.

**CLI target:** the CLI is NATS-first — it reads `DAGNATS_NATS_URL`
(default `nats://127.0.0.1:4222`). `DAGNATS_API_URL` is only the worker's
approval shim; setting it does not move the CLI. Compose publishes
`${DAGNATS_HTTP_PORT:-8080}` / `${DAGNATS_NATS_PORT:-4222}`; if a port is
already forwarded by something else, the CLI silently reads a different
server (symptom: runs stay `queued`, `workers list` empty).

## Stack

- Go 1.27 (`go.mod`), dagnats v0.0.32 (pinned), NATS JetStream embedded, worker `distroless/static`.
- Skill: `skills/turvez/SKILL.md` (+ `references/` detail files) — direct → confirm → build.

## Observability

Every model call is an `llm.complete` step (GoAI is the handler's transport,
not a second entry point); the prompt is built in a prior step so it is
persisted; quality gates are `condition` steps over the output schema; the
run KV has no TTL. Full rules and the storage map: `docs/observability.md`.

## Commits and releases

- Conventional Commits: `feat:`, `fix:`, `docs:`, `chore:`. Breaking changes
  use `!` or a `BREAKING CHANGE:` footer; release-please derives the version.
- A tool or area name is a **scope**, never a type: `chore(engram): versiona o
  pin`, not `engram: ...`. Types are the closed list in
  `scripts/commit-msg-lint.sh`; anything else is rejected by the hook **and** by
  CI. A rejected push fails only that range, so the cost is not a red main — it
  is a release that silently never happens (measured: `engram:` blocked the run
  and produced no tag and no release).
- Versioning `.engram/config.json` is deliberate (the pin must travel with the
  repo); `engram-pin.sh` writes it to `.git/info/exclude` by default, so
  un-ignoring it is a human choice. Commit it as `chore(engram):`.
- Merging the release PR tags and publishes the GitHub Release. Do not tag by
  hand after the `v0.1.0` bootstrap.
- Run `./scripts/install-hooks.sh` once per clone: pre-commit recipe scan and
  the commit-msg Conventional Commits check.
- Never move the version to 1.x: the project stays 0.x until a human explicitly
  asks for 1.0.0. `bump-minor-pre-major` keeps breaking changes in 0.x and
  `scripts/guard-version.sh` (CI) blocks a 1.x manifest.
- Ops repos pin `TURVEZ_REF` to a release tag (`v0.1.0`); SHA only for an
  unreleased commit under test.

## Don'ts

- Never execute arbitrary scripts from workflow JSON — recipes use only the 12 registered tasks.
- Never paste secret values into JSON, docs, chat, or prompts — names only (`go test ./clients/` guards this).
- Never edit definitions only in dagnats KV/console without committing to git first.
- Never invent handler `task` names or protocol fields — registry is `internal/handlers/handlers.go`.
- Never run `register`, `run start/cancel`, or `trigger disable/delete` unasked — propose the exact command and wait.
