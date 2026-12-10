# AGENTS.md — consultancy automation runtime (client spine; engine chosen
# per client: Executor default, dagnats/windmill exceptions, Dagu level 2)

## Q0 — repo type, then "automate X for a client"

- `go.mod` only = **template** (this repo, public): a real client here fails
  `go test` — they live in private `turvez-ops`.
- `TURVEZ_PIN` only = **ops repo** (data-only). Validate from the template:
  `OPS=$PWD; cd $TURVEZ_CHECKOUT && WORKFLOWS_DIR=$OPS/clients go test ./clients/`.
- Detection, ambiguous cases and the full env set: `docs/ops-repo.md`.

A client ask — `skills/turvez/SKILL.md`, "New client, from the first message":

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

- `clients/<client>/automation/<engine>/` — THE automation code. Fieldbook:
  `clients/<client>/README.md` (copy `clients/_template/FIELDBOOK.md`).
- `clients/<client>/discovery/` — **convention by presence** (absent = nothing
  changes): `<respondente>.processo.json`, `DIVERGENCIAS.md` (2+),
  `decision-tree.yaml`, `perguntas.yaml`. A **blocking** open question refuses
  the client. `references/discovery.md`.
- `clients/<client>/metrics.yaml` — cycle-report KPIs.
- `env/<client>.env.example` commits secret NAMES; `env/<client>.env` and
  `secrets/<client>/*.env.age` values never go in the template (`docs/ops-repo.md`).
- Fixtures: `executor-example/` (default engine), `example-client/` (exception path).
- Diagrams and data flow: `ARCHITECTURE.md`. `cmd/turvez/` is a **read-only**
  router (no write verb — `main_test.go` fails if one appears); handler registry:
  `internal/handlers/`, never invent a task name.

## Rules (full text: `docs/rules.md`)

The four that change what you do before reading anything else:

- **Automation code = the engine's own shape.** Executor app (TypeScript) by
  default, workflow JSON for dagnats, `flow.yaml` for Windmill. **Never arbitrary
  script exec from JSON.** A new Go handler is a last resort.
- **Secrets by NAME only** (`"auth_secret": "ACME_X"`); values live in
  `env/<client>.env` or age, never in JSON, docs, chat or a prompt.
- **Deployment is per layer** (`deployment.executor|windmill|nango`): `cloud` or
  `self_hosted`, recorded separately; silence is refused.
- **No shared names**: workflows `<client><sep><wf>` (sep in `naming.json`),
  triggers `<client>-…`, `ops/` is the platform namespace.

Everything else — language policy, broker and `access:` ceiling, alerts,
dagnats traps, sandbox routing, Windmill — is stated once in **`docs/rules.md`**.
## Commands

```bash
make validate             # THE gate: every engine with source + the contracts
go test ./...             # structure, tenancy, jq, secrets guard, engine layer
./scripts/test-decisions.sh          # tree ↔ artifacts ↔ docs (catches drift)
./scripts/test-check-executor.sh     # proves the default-engine gate fires
./scripts/check-client-artifacts.sh  # discovery schema + perguntas (absent = no-op)
./scripts/metrics-report.py clients/<client>

# dagnats engine (exception path) — propose, then wait
dagnats workflow validate <file> && dagnats workflow register <file>
```

`make validate` already runs every engine gate with source. Other verbs, the
NATS-first CLI trap, flows and deployment profiles: `docs/agent-tools.md`,
`docs/first-run.md`, `docs/workflows.md`, `docs/deployment-profiles.md`.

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

Every model call is an `llm.complete` step with its prompt built in a prior step,
so it persists; gates are `condition` steps. Storage and retention **differ per
engine** — `docs/observability.md`.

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
- `./scripts/install-hooks.sh` once per clone; ops repos pin `TURVEZ_REF` to a
  release tag (SHA only for an unreleased commit).
