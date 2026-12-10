# Fieldbook: TODO-CLIENT

> Copy to `turvez-ops/clients/TODO-CLIENT/README.md` when opening the client
> (private ops repo — never in the public template). Git is source of truth;
> KV is deploy target (same rule as recipes).
> Secret names yes, values never (`go test ./clients/` fails if one leaks).
> Diagnosis seed from degustia (if an Encorpado exists): `dores_mapeadas` → §1;
> systems mentioned → §3 (NAMES only); automations from chaining 2.2b →
> candidate recipes in §4. The reverse works too: fieldbook + fresh transcript
> feed the next diagnosis.
>
> **Better seed: `processo.json`** (degustia `modo=processo`) — it is the same
> interview, mapped for whoever builds. `cliente.*` → §1, `quantificacao.quem_faz`
> + `quantificacao.aprovacao` → §2, `sistemas.atuais` + `sistemas.pagos` → §3,
> `dor_principal.*` + `quantificacao.*` + `tentativas.*` → §4,
> `dor_principal.greenfield` + `tentativas.travas` → §6,
> `governanca.limite_do_sistema` → §6 (vira decisão de aprovação humana).
> Two fields gate the build: `aprovacao` ("nao" = no approval step needed) and
> `perguntas_abertas` (non-empty = a decision rests on a hypothesis). Mapping
> detail: `skills/turvez/references/client-intake.md` §0.
>
> **More than one respondent:** keep one `processo.json` per person under
> `discovery/` (`<respondente>.processo.json`) plus `discovery/DIVERGENCIAS.md`
> — different roles describe the same process differently, and the divergence
> is the finding, not noise. Gate: `./scripts/check-client-artifacts.sh`.

## 1. Context (5 lines)

- What the client does:
- What we automate here (1 sentence per recipe):
- Out of scope (what we do NOT do):

## 2. Contacts and decisions

| Role | Who | Channel |
|---|---|---|
| Owner at client (approves) | | |
| Day-to-day operator | | |
| Us (FDE) | | |

How they decide: (e.g. Slack #sales, 4h business-hours SLA)

## 3. Systems and secret map (names only)

| System | Use | Secret NAME | Value owner |
|---|---|---|---|
| HubSpot | deals stage=qualified | connected in the app's own account store | operator |
| Slack #sales | notify | `TODO_SLACK_WEBHOOK_URL` | us via age |

Rule: **provider OAuth/API keys are connected once, never pasted here.** Where
depends on the layer, and the default is the app itself:

- **Default engine:** the app declares the provider in `providers.ts` and the
  operator connects it in the Executor dashboard. The credential never enters
  the source tree and the agent never holds it.
- **A broker (`nango`) — only if the credential must live outside the runtime**
  (`docs/access-plane.md`): a connection tagged `turvez_client=TODO-CLIENT`,
  authorised with `./scripts/nango-connect.sh TODO-CLIENT --provider <slug>
  --link --open` (`docs/nango.md`). Record the id Nango assigns in
  `nango/connections.json` if a recipe needs it literally.

Value only in `env/TODO-CLIENT.env` (local) or `secrets/TODO-CLIENT/env.age`.

## 3.1 Access plane (only if the client's agents call tools)

Skip unless `access.enabled: true` in `client.yaml`. Design:
`docs/access-plane.md`; the tool comparison: `docs/tooling.md`.

| Decision | Answer |
|---|---|
| Broker plane | `client` (default; their infra) / `cloud` (their account and card) / `shared` (pilot, `data_class: normal` only) |
| Identity | `org` (recommended: one connection, agent acts as the company) or `per-user` (`<client>:<user>`, only for per-person attribution/approval) |
| Ceiling | `catalog/policy.yaml` — providers, kinds, approval per kind, `max_grants` |
| Who is the custodian of the OAuth grant | (contract language — the client, or us and priced) |
| Kill switch | who can revoke every grant for this tenant, and how |

Rule: a provider the client has not approved does not go in the ceiling, and a
provider in the ceiling is not exposed until a grant exists. The ceiling is
policy (git, reviewed); grants are state (broker, self-serve).

## 4. Recipes and triggers

| Recipe | Trigger | Trigger id |
|---|---|---|
| `TODO-CLIENT/hubspot-qualified-to-slack` | webhook `/hooks/TODO-CLIENT/lead` | `TODO-CLIENT-lead-webhook` |
| `TODO-CLIENT/nightly-sync` | cron `0 2 * * * UTC` | `TODO-CLIENT-nightly-sync-cron` |

Conventions: workflow `<client>.<wf>`, trigger `<client>-…`, webhook contains `<client>`.
The separator lives in `naming.json` at the template root; change it there, then run
`scripts/rename-workflows.sh --apply`.

## 5. Operation (copy-paste)

Executor clients (`engine: executor`, the default) — an app, not a recipe:

```bash
CLIENT=TODO-CLIENT
./scripts/check-executor.sh                      # structure, no server
executor apps create --name "$CLIENT example" --files clients/$CLIENT/automation/executor/apps/example
executor apps deploy --app <id> --files clients/$CLIENT/automation/executor/apps/example
# runs: the app's Workflows tab (start, result, failure reason, terminate)
# pending approvals: the dashboard, or the prompt of the agent that asked
```

An empty `automation/executor/` fails the gate: the scaffold installs an example
app, so nothing there means the gate validates nothing. Detail:
`skills/turvez/references/executor.md`.

dagnats clients (`engine: dagnats`) — the recipe path:

```bash
CLIENT=TODO-CLIENT
dagnats workflow validate clients/$CLIENT/automation/dagnats/*.json
./scripts/register-workflows.sh $CLIENT
dagnats run start "$CLIENT/<wf>" '{"lead_id":"test-1"}' --watch
dagnats run list --workflow=$CLIENT/
dagnats dlq list --run=<run-id> && dagnats dlq replay --run=<run-id>
dagnats trigger disable <client>-<id>  # rollback: enable back
```

Alerts: `on_failure` → notify (layer 1) + `ops.dlq-watchdog` (layer 2) + external `GET /health` probe (layer 3). See `docs/alerting.md`.

Windmill clients (`engine: windmill`): the commands above are the dagnats path.
Use `wmill flow preview <dir>` then `wmill flow push <dir> "f/<client>/<flow>"`
one item at a time — never `wmill sync push` (`skills/turvez/references/windmill.md`).

## 5b. Retention (agree before go-live, per store)

`docs/observability.md` rule 7 applies to every engine: **retention is a
deployment decision, not a config default**, and an auditor reads it as one row
per store. Fill this in when the client asks "where is the record of what ran?".

| Store | Window | Who agreed | Purge / export |
|---|---|---|---|
| Tool calls (Activity) | 30d — engine-managed, not configurable | | export if longer is required |
| Traces | 7d / ≤1 GiB by default, or OTLP to our collector | | point OTLP at our store |
| Workflow runs + step receipts | TODO-CLIENT | | |
| LLM prompts + responses | TODO-CLIENT | | |

## 6. Decisions (log, 1 line each)

- 2026-10-24: approval threshold = 10000 because… (who asked)
- …: new handler? no — `transform.json` + `skip_if` covered it
- …: node language? Go (the policy) — TS/Python only for a WAC orchestrator
- …: what became reusable? (new template in `clients/_template/`? pattern that
  becomes a handler? — productize: what this client taught that the next one gets for free)

## 7. Extract (stage 3, if needed)

See `docs/isolating-a-client.md`. Summary: copy `clients/TODO-CLIENT/` + `env.age`, `register` on the new host, repoint webhooks, `disable` on the old one.
