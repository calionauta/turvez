# AGENTS.md — consultancy automation runtime (client spine; engine chosen
# per client: Executor default, dagnats/windmill exceptions, Dagu level 2)

## Q0 — repo type, then "automate X for a client"

- `go.mod` only = **template** (this repo, public): a real client here fails
  `go test` — they live in private `turvez-ops`.
- `TURVEZ_PIN` only = **ops repo** (data-only). Validate from the template:
  `OPS=$PWD; cd $TURVEZ_CHECKOUT && WORKFLOWS_DIR=$OPS/clients go test ./clients/`.
- Detection, ambiguous cases and the full env set: `docs/ops-repo.md`.

Client ask (`skills/turvez/SKILL.md` → "New client, from the first message"), in
order:

1. No `clients/<client>/` → new client. Scaffold with
   `./scripts/new-client.sh <client>` **in the ops repo**, never here. `executor`
   is the default and needs no `--engine=` flag; every other engine needs a
   recorded `engine_reason:`. Do not propose a broker, Postgres or Windmill
   unless Q0.1 fires.
2. Nobody mapped how they work (no fieldbook, no `discovery/*.processo.json`) →
   send them the **degustia** interview in `processo` mode
   (`references/client-intake.md` §0); never run discovery in this repo. It
   arrives by MCP (`https://degustia-mcp.calionauta.com/mcp`), else the public
   skill, else a local checkout (`docs/distribution.md`). Absent, **say so** —
   never invent a `processo.json`.
3. Engine → Q0.1. Any non-default needs `engine_reason:` naming the contract
   clause (`go test` enforces it).
4. `references/proposal-questions.md` before a proposal, not before a build. A
   blocking open question refuses the client.

## Don'ts

- Never execute arbitrary scripts from workflow JSON — recipes use only the 12 registered tasks.
- Never paste secret values into JSON, docs, chat, or prompts — names only (`go test ./clients/` guards this).
- Never edit definitions only in dagnats KV/console without committing to git first.
- Never invent handler `task` names or protocol fields — registry is `internal/handlers/handlers.go`.
- Never run `register`, `run start/cancel`, or `trigger disable/delete` unasked — propose the exact command and wait.

## Engines (Q0.1 — before touching automation code)

The engine is per client in `clients/<client>/client.yaml`; the default comes
from `engines.json`, and the manifest always wins. Criteria and cost of being
wrong: `docs/client-spine.md#choosing-the-engine`.

| engine | when | source |
|---|---|---|
| `executor` **default** | nothing rules it out — do not ask, do not confirm | `automation/executor/apps/<app>/` |
| `dagnats` | the contract **forbids code an agent wrote from running at runtime**, or requires a closed typed task set proven before a run | `automation/dagnats/*.json` |
| `windmill` | someone other than us operates a form/dashboard, or step-level replay is required | `automation/windmill/` |
| `dagu` | level 2 only: recurrent shell/SSH/backup on the host, no LLM, no approval, no UI | `automation/dagu/*.yaml` |

- Dead criteria, never revive: AGPL, "avoid Postgres", "one binary instead of
  two", "it has an approval gate". The default wins all four.
- **Credential is a layer, not an engine** (`engines.json` →
  `credential_layers`): a fresh client gets **no broker**. Add one only when the
  credential must live outside the runtime (`docs/access-plane.md`).
- **Genkit is a capability, not an engine** — never in `engines.json`
  (`docs/genkit.md`). Scaffold `./scripts/new-agent-service.sh <client>`, gate
  `./scripts/check-agent-template.sh`. One engine per client; never migrate one
  unasked; the converter (`./scripts/convert-to-windmill.py`) emits a skeleton,
  never a finished port.
- Default-engine surfaces, traps, deploy: `skills/turvez/references/executor.md`.
  Follow `./scripts/check-executor.sh`, not memory.

## Layout

- `clients/<client>/automation/<engine>/` — THE automation code. Fieldbook in
  `clients/<client>/README.md` (copy `clients/_template/FIELDBOOK.md`).
- `clients/<client>/discovery/` — **convention by presence**: one
  `<respondente>.processo.json` per interview, `DIVERGENCIAS.md` (2+),
  `decision-tree.yaml`, `perguntas.yaml` (a **blocking** open question refuses
  the client). Absent folder = nothing changes.
  `references/discovery.md`, `references/proposal-questions.md`.
- `clients/<client>/metrics.yaml` — service KPIs for the cycle report.
- `env/<client>.env.example` — secret names (commit). `env/<client>.env` —
  values, never committed. `secrets/<client>/*.env.age` ciphertext is OK in
  **ops repos only**.
- Template keeps only `_template/ executor-example/ example-client/ ops/
  personal/` (`docs/ops-repo.md`): `executor-example/` is the default-engine
  fixture, `example-client/` the exception-path one.
- Components, diagrams, data flow: `ARCHITECTURE.md`. `cmd/turvez/` is a
  **read-only** router (no write verb by design — `main_test.go` fails if one
  appears); handler registry: `internal/handlers/`, never invent a task name.

## Rules

- Automation code = the engine's own shape: an Executor app (TypeScript) by
  default, workflow JSON for dagnats, `flow.yaml` for Windmill. **Never
  arbitrary script exec from JSON.** A new Go handler is a last resort (typed
  I/O, table tests, human review) — recipes plus the 12 generic tasks first.
- Secrets by NAME in JSON (`"auth_secret": "ACME_X"`), values only in
  `env/<client>.env` or age. Provider credentials are never a value here:
  connected once in the engine's account store or a broker (`docs/secrets.md`).
- Language follows the engine, not preference: Go for Windmill/dagnats nodes and
  services, TypeScript for an Executor app. `domain/` must not import `apps`.
  Normative: `docs/language-policy.md`; gates `lint-scripts.sh`,
  `check-executor.sh`.
- Deployment is per layer (`deployment.executor|windmill|nango`): `cloud` or
  `self_hosted`, recorded separately, asked by `new-client.sh`. Silence is refused.
- A broker is per client and opt-in, never scaffold inheritance (`NANGO_CLIENT_ID`
  scopes it; `--shared` is a `data_class: normal` pilot). `access:` in
  `client.yaml` + the ceiling in `catalog/policy.yaml`; `identity` is explicit
  (`org` recommended, `per-user` only for per-person attribution). **Never paste
  a credential value** — connect via `./scripts/nango-connect.sh <client>
  --provider <slug> --link --open`. `go test ./clients/` +
  `clients/credentials_test.go` enforce all of it.
- Tenancy: no shared names. Workflows are `<client><sep><wf>` (sep in
  `naming.json`), triggers `<client>-…`, webhook paths carry `<client>`; `ops/`
  is the platform namespace. Register per client.
- Alerts: every production automation needs a failure path to a human, never
  only the console — `on_failure`, the DLQ watchdog, a probe on `GET /health`.
  Wiring: `docs/alerting.md`.
- dagnats traps (silent at run time — read before editing a recipe): a trigger
  run arrives as `{…, "data": …}`, so open recipes with `((.data // .) | …)`.
  Rest: `docs/writing-recipes.md#dagnats-traps-verified-against-the-pinned-upstream-source`.
- Recurrent shell work never goes into a product engine: `docs/sandbox-policy.md`
  and `docs/script-execution.md`. One-offs via `scripts/sandbox-run.sh`.
- Windmill: never `wmill sync push` (it deletes remote items); one flow at a
  time after `wmill flow preview`, and logic in Go/TS scripts, not YAML
  expressions (`skills/turvez/references/windmill.md`).

## Commands

```bash
make validate                  # THE gate: every engine with source + the contracts
go test ./...                  # structure, tenancy, jq, secrets guard, engine layer
./scripts/test-decisions.sh    # tree ↔ artifacts ↔ docs (catches doc drift)
./scripts/test-check-executor.sh  # proves the default-engine gate actually fires
./scripts/lint-scripts.sh      # script language policy (Go vs TS/Python)
./scripts/check-client-artifacts.sh  # discovery schema + perguntas (absent = no-op)
./scripts/metrics-report.py clients/<client>   # cycle report

# dagnats engine (exception path)
dagnats workflow validate <file> && dagnats workflow register <file>   # propose, wait
```

`make validate` runs each engine gate that has source, so do not call them one by
one unless debugging. Other `dagnats` verbs (`run`, `trigger`, `dlq`, REST):
`docs/agent-tools.md`; first run `docs/first-run.md`; flows `docs/workflows.md`;
deployment profiles `docs/deployment-profiles.md`.

**CLI target:** NATS-first (`DAGNATS_NATS_URL`); `DAGNATS_API_URL` is only the
approval shim and does not move the CLI. A port already forwarded elsewhere
makes it read another server — symptom: runs stay `queued`, `workers list` empty.

## Stack

Go 1.27 (`go.mod`), dagnats v0.0.32 pinned, NATS JetStream embedded, worker
`distroless/static`. Skill: `skills/turvez/SKILL.md` + `references/`.

## Keeping ARCHITECTURE.md honest

`ARCHITECTURE.md` is the decision record; `docs/` is the reference.

- **Status line first:** `Status: accepted (YYYY-MM-DD)`, then `revised (…)`
  when a decided area changes. A reversed decision is marked **superseded by
  `<link>`**, never rewritten — the reversal stays visible.
- **Alternatives are argued in `docs/`, not in the record.** The record states
  the choice, the evidence and what it replaced.
- The **default engine**, the **engine count** and the **language rule** are
  copied across `AGENTS.md`, `ARCHITECTURE.md` and `engines.json` — change them
  in one commit. `engines.json` wins; `test-decisions.sh` fails on disagreement.

## Observability

Every model call is an `llm.complete` step with the prompt built in a prior step,
so it persists; gates are `condition` steps. The storage map **differs per
engine** and retention is agreed per store, not defaulted —
`docs/observability.md`.

## Commits and releases

- Conventional Commits: `feat:`, `fix:`, `docs:`, `chore:`. Breaking changes
  use `!` or a `BREAKING CHANGE:` footer; release-please derives the version.
- A tool or area name is a **scope**, never a type: `chore(engram): …`, not
  `engram: …`. Types are the closed list in `scripts/commit-msg-lint.sh`, and a
  rejection fails that range silently — no red main, just a release that never
  happens. Commit `.engram/config.json` as `chore(engram):`.
- Merging the release PR tags and publishes the GitHub Release. Never tag by
  hand after the `v0.1.0` bootstrap. Never move the version to 1.x without a
  human asking: `guard-version.sh` (CI) blocks a 1.x manifest.
- `./scripts/install-hooks.sh` once per clone (pre-commit scan + commit-msg).
- Ops repos pin `TURVEZ_REF` to a release tag; SHA only for an unreleased commit.
