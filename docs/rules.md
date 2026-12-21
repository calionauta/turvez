# Rules — the normative constraints, in full

`AGENTS.md` keeps the ones an agent must know *before* opening a file. This page
holds the rest: same rules, stated once, with the document that owns each one.

Nothing here is new. It was previously in `AGENTS.md` and is moved, not rewritten,
because the file had grown past what a model reliably reads — rules at the bottom
of a long list are the ones it ignores.

## Code shape

- Automation code = the engine's own shape: an Executor app (TypeScript) by
  default, workflow JSON for dagnats, `flow.yaml` for Windmill. **Never
  arbitrary script exec from JSON.** A new Go handler is a last resort (typed
  I/O, table tests, human review) — recipes plus the 12 generic tasks first.

## Secrets and credentials

- Secrets by NAME in JSON (`"auth_secret": "ACME_X"`), values only in
  `env/<client>.env` or age. Provider credentials are never a value here:
  connected once in the engine's account store or a broker (`docs/secrets.md`).
- **Never paste a credential value** — connect it in the engine's own accounts
  (Executor dashboard, default) or, only when a broker is chosen, via
  `./scripts/nango-connect.sh <client> --provider <slug> --link --open`.

## Language

- Language follows the engine, not preference: Go for Windmill/dagnats nodes and
  services, TypeScript for an Executor app. `domain/` must not import `apps`.
  Normative: `docs/language-policy.md`; gates `lint-scripts.sh`,
  `check-executor.sh`.

## Deployment

- Deployment is per layer (`deployment.executor|windmill|nango`): `cloud` or
  `self_hosted`, recorded separately, asked by `new-client.sh`. Silence is
  refused — the repo never infers it.
- Profiles, gateway placement and what a profile does *not* buy you:
  `docs/deployment-profiles.md`. Isolation is checked by
  `./scripts/verify-isolation.sh`.

## Credential broker (opt-in)

- A broker is per client and opt-in, never scaffold inheritance
  (`NANGO_CLIENT_ID` scopes it; `--shared` is a `data_class: normal` pilot).
  `access:` in `client.yaml` + the ceiling in `catalog/policy.yaml`; `identity`
  is explicit (`org` recommended, `per-user` only for per-person attribution).
  `go test ./clients/` + `clients/credentials_test.go` enforce all of it.
  Detail: `docs/access-plane.md`, `docs/nango.md`.

## Knowledge companion (opt-in)

- One provider per client: `knowledge: none | retrieval | foundry` in
  `client.yaml` (default `none`, `knowledge.json`); a capability, never an
  engine. `go test ./clients/` reads provider names and requirement rules from
  `knowledge.json` (foundry: `runtime: dedicated`; sensitive: `infra: client`).
- `foundry` = Helix Foundry read-only appliance for cross-source/ontology/cited
  Q&A or a client team exploring, on `runtime: dedicated`, with `infra: client`
  for `data_class: sensitive`; never alongside `retrieval`, never installed
  automatically, never given write credentials. Runbook and integration
  contract: `docs/knowledge.md`.
- Documents without Foundry: route-then-read fallback, eval-gated ladder; no
  separate vector DB and no in-house graph/RAG build (`docs/retrieval.md`).
- Decide with
  `./scripts/knowledge-pick.sh <client> [--documents|--cross-source|--client-team|--ontology]`;
  it is read-only and surfaces requirement gaps and manifest/trigger mismatch.

## Tenancy

- No shared names. Workflows are `<client><sep><wf>` (sep in `naming.json`),
  triggers `<client>-…`, webhook paths carry `<client>`; `ops/` is the platform
  namespace. Register per client. Detail: `docs/isolating-a-client.md`.

## Alerts

- Every production automation needs a failure path to a human, never only the
  console — `on_failure`, the DLQ watchdog, a probe on `GET /health`. Wiring:
  `docs/alerting.md`.

## dagnats traps

- Silent at run time, so read before editing a recipe: a trigger run arrives as
  `{…, "data": …}`, so open recipes with `((.data // .) | …)`. The rest:
  [`docs/writing-recipes.md#dagnats-traps-verified-against-the-pinned-upstream-source`](writing-recipes.md#dagnats-traps-verified-against-the-pinned-upstream-source).

## Where work runs

- Recurrent shell work never goes into a product engine:
  `docs/sandbox-policy.md` and `docs/script-execution.md`. One-offs via
  `scripts/sandbox-run.sh`.

## Windmill (exception path)

- Never `wmill sync push` (it deletes remote items); one flow at a time after
  `wmill flow preview`, and logic in Go/TS scripts, not YAML expressions
  (`skills/turvez/references/windmill.md`).
