# Executor — the default engine

`engine: executor` in `clients/<client>/client.yaml`. Source lives in
`clients/<client>/automation/executor/apps/<app>/`.

It is the default because it needs nothing beside itself: an app holds its own
accounts, its own storage, its own schedules and its own approvals, and the whole
thing is one container with an embedded database. No Postgres, no broker, no
licence, no second service to operate.

Facts below are checked against **executor 2.0.0-beta.80** as pinned in this
repo. Upstream re-checked on 2026-12-21 (latest release
**2.0.0-beta.96**): the same surfaces plus OAuth2 providers, orgs/groups,
host allowlist/request placement, `provider.many()` + `accountRouter`, and MCP
endpoints with scoped OAuth connections (`/mcp?connection=<id>`) — see
`docs/tooling.md`. Bump the pin only after re-verifying `scripts/check-executor.sh`
against a host. File names are the runtime's contract, not ours — the entry
point is `index.ts`, not `app.ts`.

## One app = one directory = one deploy = one rollback

```
automation/executor/
  apps/
    crm/                        # the unit of deploy, rollback and approval
      index.ts                  # ENTRY POINT. default-exports defineApp(...)
      package.json              # REQUIRED. declares the `apps` framework dependency
      requirements.ts           # which accounts this app needs (empty is valid)
      providers.ts              # defineProvider: auth method, hosts, health
      tools.ts                  # queries + mutations the agent reaches
      workflows.ts              # durable steps, retries, sleeps
      schedules.ts              # appCron / userCron
      webhooks.ts               # handle + signature verification
      domain/                   # portable. MUST NOT import `apps`
      migrations/0001_init.sql  # applied in order at deploy, before activation
      skills/<name>/SKILL.md    # instructions the agent reads through `skills`
      ui/                       # optional: main.tsx + index.html
    _shared/                    # code shared between apps (underscore = not an app)
```

The rule that makes an engine change cheap: **`domain/` never imports `apps`**
(and never a `wmill` or dagnats import either). It is what survives a migration,
and it is testable with no server. `scripts/check-executor.sh` fails the build
when that import appears — and `scripts/test-check-executor.sh` proves the check
fires.

The surfaces are the *shape of the files*, not a fourth folder. There is no
`executor/tools.ts` next to `domain/`: a tool and the workflow that calls it
change together, so they live in the same app directory.

## What each surface is for

| File | Holds | Trap |
|---|---|---|
| `index.ts` | `export default defineApp(requirements, { tools, workflows, schedules, webhooks })` | the factory may be async (`async (ctx) => ({...})`); the file name is fixed |
| `package.json` | `dependencies.apps` = the framework version **the host reports** | get it from `executor apps framework`; a wrong version fails the build |
| `requirements.ts` | `{ user: { accounts: {...} } }` or `{ app: { accounts: {...} } }` | `user` accounts are per caller; an **unattended schedule or webhook needs `app`** accounts or it runs with nobody's credential |
| `providers.ts` | `defineProvider({ name, auth, hosts, health })` | `hosts` is not decoration: credentials go only to those hosts, and declaring a `request` **requires** it (the runtime refuses a provider that omits it) |
| `tools.ts` | `query(...)` reads, `mutation(...)` writes | every mounted tool is reachable by the agent; gate a risky one with `approval: always()` from `apps/operations/approval` |
| `workflows.ts` | `workflow({input, output}, async (ctx, input) => …)` with `ctx.step.do` | the body has **no `ctx.sql`** — read with `step.runQuery`, write with `step.runMutation` |
| `schedules.ts` | `appInterval`/`appCron`/`userInterval`/`userCron` | cron runs in **UTC** unless `timezone` is passed; a `user*` schedule needs a user present |
| `webhooks.ts` | handler + signature verification + register/unregister lifecycle | the registration retries; a throwing handler is not a retried delivery |
| `migrations/*.sql` | numbered schema changes, applied in one transaction | recorded by **content hash**: editing an applied file fails the deploy, removing `migrations/` fails it too |
| `skills/<n>/SKILL.md` | `name` + `description` frontmatter, then instructions | this is what the agent reads *before* calling tools; without it the agent guesses |

## Two policy surfaces, not one

The repo's ceiling (`catalog/policy.yaml`) says what the **client may use**; the
app's `approval` rule says what **this call may do without a human**. Both are
code-reviewed in git, and they answer different questions:

| Question | Where it lives | Who answers |
|---|---|---|
| May this client use HubSpot at all, and with which scopes? | `clients/<client>/catalog/policy.yaml` (ceiling) | us, at intake |
| May this specific call run unattended? | `approval: always()` / a function over the input | whoever owns the app |

A tool with `approval: denied()` is blocked in every mode; `user-approval` defers
to the connection's delivery mode. `withApprovals(router, fn)` applies one rule
across an imported OpenAPI/GraphQL/MCP router, so a whole "every mutation needs
approval" policy is one line rather than per-tool bookkeeping. Keep the ceiling in
`catalog/policy.yaml` anyway: it is what survives an engine change, and it is the
only place that says *no* before an app exists.

## Credentials

The app **never sees a raw key it read from a file**, and neither does the agent.
The operator connects the account once in the Executor dashboard; the app attaches
it at call time; the agent, reaching the app through the single MCP endpoint, only
sees `skills` and `execute`.

Upstream re-check (2.0.0-beta.96, 2026-12-21) confirms this layer covers what
used to argue for a broker beside the default engine: `defineProvider` supports
secrets and OAuth2 (discovery/PKCE), health checks, `hosts` + opaque handles and
response masking; accounts can be **user-scoped** (per caller) or **app-scoped**
(unattended runs); `provider.many()` + `accountRouter` chooses among several
accounts of one provider; orgs/groups carry roles; and an MCP endpoint can mint a
scoped OAuth connection restricting which app, accounts, tools and events an
external agent gets. A broker is still the answer for a non-Executor engine, an
external policy ceiling/audit, or the 1,000+ prebuilt provider configs.

So provider secrets do **not** go in `env/<client>.env`. That file holds only
secrets that are ours (a database URL, an internal API key, a webhook URL). If a
credential must live in a broker separate from execution, that is a different
decision — see "when NOT to use it" below.

## Retries, failures, approvals

- `ctx.step.do(name, { retries: { limit, delay, backoff }, timeout }, fn)` — each
  step is checkpointed, so a retry resumes instead of replaying the whole run.
- `throw new NonRetryableError(...)` fails immediately instead of burning the
  retry budget on an error that will never succeed.
- `ctx.step.sleep` / `sleepUntil` pause **without holding a worker**.
- A run keeps the app version and account ids it started with, so deploying
  mid-run does not change the credentials under a running workflow.
- Runs: the app's **Workflows** tab (start, result, failure reason, terminate).
  There is **no per-step replay** — that is the one diagnostic capability Windmill
  still has over it, and it is why "step replay is required" is a Windmill signal.
- Approvals are per tool and can depend on the input, so "refunds over 10k need
  approval" lives in the tool, not in a second workflow. This replaces the
  `opshttp` shim, and it is why "needs an approval" is not a reason to pick
  another engine.

## Operate and observe

| What | Where | Retention |
|---|---|---|
| Tool calls (what ran, who, which account, ok, duration) | **Activity** page, `call_…` reference | 30 days, older records deleted |
| Traces (app build, account lookup, stored-data query, upstream call) | bundled OTLP collector; `EXECUTOR_MOTEL_DATA_DIR` on self-host | 7 days / ≤1 GiB, oldest evicted; or export OTLP to your own collector |
| Workflow runs + step receipts | the app | **agreed per client** — see below |
| Process logs | `executor-selfhost.jsonl` (self-host) | 4 rotated archives, ~10 MiB each |

**Retention is a deployment decision, not a config default** — same rule the
dagnats KV already had (`docs/observability.md`). A run history that lasts forever
and a tool-call log that self-deletes after 30 days is a gap an auditor will find,
so agree the window with the client and write it in the fieldbook.

## Deploy

```bash
executor apps framework    # the version package.json must declare
executor apps create --name "<Client> <App>" --files automation/executor/apps/<app>
executor apps deploy --app <id> --files automation/executor/apps/<app>
```

Every deploy is a new version you can roll back. Migrations run before the new
version activates. Pushing git updates **working source** only — it does not
activate a version, so `deploy` is a separate step.

Self-host is one container:

```bash
docker run -d --name executor --init --restart unless-stopped \
  -p 127.0.0.1:4400:4400 -v executor-data:/app/data \
  ghcr.io/usefulsoftwareco/executor-selfhost:2.0.0-beta.80
```

Moving hosts means moving the volume too, or the accounts and app storage stay
behind. Provider accounts are re-connected, not copied: they are state in the
instance, never a file in git.

## When NOT to use it

| Signal | Goes to |
|---|---|
| the contract forbids **code an agent wrote from running at runtime**, or needs a closed typed task set proven before a run | `dagnats` |
| a form/dashboard **someone else operates**, or step-level replay is a stated requirement | `windmill` |
| recurrent **shell/SSH/rsync/backup** on the host, no LLM, no approval, no UI | `dagu` (level 2) |
| the credential must live **outside** the execution runtime (a non-Executor engine, several agents on one connection, or a policy ceiling/audit outside the engine) | add a broker (`nango`) on top of whichever engine — this is a layer, not a different engine. `data_class: sensitive` instead moves the runtime to the client's perimeter |

The first row is the only one that is genuinely non-negotiable, because it is a
procurement clause rather than a preference: Executor's premise is that an agent
writes a short program and it runs, and no configuration turns that premise off.

## Gates

```bash
./scripts/check-executor.sh        # structure: entry point, package.json, domain/ purity, migrations
./scripts/test-check-executor.sh   # proves each of those checks fails on a planted defect
make validate                      # runs both for every client on this engine
go test ./clients/                 # manifest, tenancy, engine declared == source present
```

An empty `automation/executor/` is a **failure**, not a draft: the scaffold
installs an example app, so an empty directory means the gate would validate
nothing while reading as green.

## What transfers if you migrate

Written down because it is the point of the layout — these stay valid on any
engine:

- `domain/` — types, rules, pure functions. No engine import.
- `migrations/*.sql` — plain SQL; another engine reads the same schema.
- `skills/<name>/SKILL.md` — Markdown is the cross-engine format for teaching an
  agent (Windmill apps, Claude Code and this repo's own skills all read it).
- The "one unit = one deploy = one rollback" grouping, and the rule that the
  engine-specific layer stays thin.
- `client.yaml`, `catalog/policy.yaml`, evals and the fieldbook — they never
  described the engine, which is why changing the engine leaves them alone.
