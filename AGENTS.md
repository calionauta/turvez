# AGENTS.md — consultancy automation runtime (client spine; engine chosen
# per client: Windmill default, dagnats exception, Dagu level 2)

## Repo type (Q0 — check before anything else)

- `go.mod` only = **template** (this repo, public). Real clients forbidden here
  (`go test` fails them) — they live in private `turvez-ops` (`docs/ops-repo.md`).
- `TURVEZ_PIN` only = **ops repo** (private, data-only). Validate from the
  template checkout: `OPS=$PWD; cd $TURVEZ_CHECKOUT && WORKFLOWS_DIR=$OPS/clients go test ./clients/`.
- Env: `TURVEZ_CHECKOUT` (template clone), `TURVEZ_OPS_DIR` (ops root),
  `WORKFLOWS_DIR` (override for tests/register).

## Engines (Q0.1 — before touching automation code)

- The repo is the **spine**; the engine is per client, in
  `clients/<client>/client.yaml` (`docs/client-spine.md`).
- `engine: windmill` — **the default** (`engines.json`), scaffolded by
  `scripts/new-client.sh`. One instance, workspace per client, UI/forms,
  step-level replay, code steps. Source in `clients/<client>/automation/windmill/`;
  gate `./scripts/check-windmill.sh`.
- `engine: dagnats` — the exception path: Go worker + 12 typed handlers, one
  binary, `go test` gate. Chosen with `--engine=dagnats` when the contract needs
  typed contracts, native approvals, no arbitrary code, or AGPL/Postgres is a
  problem. Source in `clients/<client>/automation/dagnats/*.json`.
- `engine: dagu` — **level 2 only** (script-shaped recurrent jobs), declared in
  `engines.json` so `client.yaml`, the scaffold and `validate.sh` agree. It is
  not a product surface: never move an LLM/approval job there, and never run it
  beside another engine. Source in `clients/<client>/automation/dagu/*.yaml`;
  criteria in `docs/script-execution.md`.
- Default comes from `engines.json` (one place). The manifest always wins: an
  explicit `engine:` in `client.yaml` is honored. Criteria:
  `docs/client-spine.md#choosing-the-engine`.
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
- `clients/<client>/automation/dagnats/*.json` — THE automation code. `clients/_template/` — skeletons.
- `clients/<client>/README.md` — per-client fieldbook (copy from `clients/_template/FIELDBOOK.md`).
- `clients/<client>/discovery/` — **convention by presence**: `<respondente>.processo.json`
  (one per interview), `DIVERGENCIAS.md` (2+ respondents), `decision-tree.yaml`,
  `perguntas.yaml` (proposal questions for IT/legal/leadership; a **blocking** one
  still open refuses the client). Absent folder = nothing changes.
  `skills/turvez/references/discovery.md`, `references/proposal-questions.md`.
- `clients/<client>/metrics.yaml` — service KPIs for the cycle report (not step evals).
- `env/<client>.env.example` — secret names (commit); `env/<client>.env` — values (never).
- `secrets/<client>/*.env.age` — ciphertext OK in git **in ops repos only**. `docs/` — expanded refs.
- Template keeps only `_template/ example-client/ ops/ personal/` (see `docs/ops-repo.md`).

## Rules

- Automation code = workflow JSON. New Go handler = last resort: only if
  unexpressible via recipe + generic tasks; needs typed I/O, env secrets,
  timeouts, table tests, human review. Never arbitrary script exec from JSON.
- Secrets by NAME in JSON (`"auth_secret": "ACME_X"`); values only in env/age.
- Script nodes are **Go** in both engines. TypeScript/Python only for a Windmill
  WAC orchestrator that dispatches to Go scripts (`taskScript`/`taskFlow`) —
  `docs/language-policy.md`, gate `./scripts/lint-scripts.sh`.
- Deployment is per layer: `deployment.windmill` and `deployment.nango` record
  whether each layer runs `cloud` or `self_hosted`, separately; `new-client.sh`
  asks for each one and the manifest test refuses silence.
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
- dagnats v0.0.32 traps: `on_failure` targets need `aux_steps` + no
  `depends_on`; `sleep`/`approval` steps take no `task`; `map` = 1 dep
  emitting an array; trigger runs arrive as `{…, "data": …}` — open recipes
  with `((.data // .) | …)`; cron schedules default to UTC (`cron_timezone`
  overrides). Durations accept integer ns (`30000000000`) **or** Go strings
  (`"30s"`), and `$schema` is accepted (optional). Allowed/excluded engine
  surfaces: `docs/writing-recipes.md#what-the-engine-allows-in-this-runtime`.
- Windmill: no dependency of this repo, and not a global default. Never `wmill sync
  push` (deletes remote items); push one flow at a time after `wmill flow
  preview`. Keep logic in Go/TS scripts, not in YAML expressions
  (`skills/turvez/references/windmill.md`).
- Sandbox/where-to-run: recipes need no external sandbox (`validate` + `go test`);
  one-off scripts via `scripts/sandbox-run.sh`; recurrent script-shaped jobs via
  Dagu ad-hoc, Windmill by migration (see `docs/sandbox-policy.md`, `docs/script-execution.md`).

## Commands

```bash
# every checkout, both engines
make validate            # every engine with source (dagnats + windmill)
                         # + the decision-tree contract (scripts/test-decisions.sh)
go test ./...            # structure, tenancy, jq expressions, secrets guard
./scripts/check-windmill.sh   # windmill lint gate (no worker needed)
./scripts/test-decisions.sh   # tree ↔ artifacts: branches, engines, libs, doc links
./scripts/check-client-artifacts.sh  # discovery/*.processo.json vs degustia's schema +
                                 # decision-tree.yaml branch provenance + perguntas.yaml
                                 # open blocking questions (absent = no-op)
./scripts/metrics-report.py clients/<client>   # cycle report from metrics.yaml

# dagnats engine
dagnats workflow validate <file> && dagnats workflow register <file>
dagnats run start <client>.<wf> '<json>' --watch | --json
dagnats run status|events|output|inspect <run-id> [--last]
dagnats run list [--workflow=<client>.<wf>]   dagnats run cancel <run-id>
dagnats run signal <run-id> approval '{"approved":true}'
dagnats trigger create <wf> --cron="0 2 * * *" [--tz=UTC] | --webhook=/hooks/<client>/x | --subject="s"
dagnats trigger test "<expr>" --count=3   dagnats trigger list|enable|disable|delete <id>
dagnats dlq list --run=<id>   dagnats dlq replay --run=<id>   dagnats trace <run-id>
curl -X POST $OPS/ops/approvals/<run> -H "Authorization: Bearer $TOK" -d '{"approved":true}'
```

REST: `POST /workflows|/runs|/runs/{id}/cancel|/runs/{id}/signal/{n}|/runs/{id}/approval/{s}?action=approve|reject&token=…`.
First run + traps: `docs/first-run.md`. Flows and formats: `docs/workflows.md`. Client deployment model (embedded vs
managed vs multi-tenant, gateway placement): `docs/deployment-profiles.md`.
Full CLI/API reference: `docs/agent-tools.md`. After edits: `go test ./...`, `dagnats workflow validate`.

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
