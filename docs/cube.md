# Cube Core: optional metrics semantic layer

Status: opt-in architecture guide (2026-12-21). It adds **no runtime
dependency** and no manifest field yet. `docs/tooling.md` records the licence
and trigger; this page is how a human or an agent integrates it when the first
client earns it.

Cube Core is **not an engine, not a knowledge provider** (`docs/knowledge.md`)
and not a credential broker. It is a headless **metrics/semantic layer**:
metrics, dimensions, joins and access rules are defined as code, then exposed
over SQL, REST and GraphQL for BI tools, apps and agents. It does not answer
questions over documents and it never executes actions or writes to a client's
systems.

Source facts verified on **2026-12-21** at `github.com/cube-js/cube`: repository
active, latest release `v1.8.45` (2026-12-18), licence dual Apache-2.0 / MIT
(root LICENSE defaults to Apache-2.0 unless a file/package says otherwise).
Commercial **Cube** is a separate managed analytics platform — do not quote one
licence or feature set for the other.

## When it enters a client

Only on an explicit trigger:

- the client has a **SQL source** (Postgres, MySQL, a warehouse) and governed
  metrics that **2+ consumers** need to share (BI, an app, an agent, a report);
- many dimensions/joins/access rules make hand-written SQL or duplicated
  dashboards diverge — a definition change should happen once in review;
- the client asks for a semantic layer / metrics API, or already has a Cube
  model.

It is **not** the answer when:

- the need is a single KPI or a one-off report: declare it directly in
  `clients/<client>/metrics.yaml` (`manual`, `engine-runs` or `external-http`);
- the source is a SaaS API, not SQL: call it as a tool through the engine
  (`docs/retrieval.md` split);
- the ask is documents/ontology Q&A: `knowledge: retrieval` or `foundry`;
- the client needs write actions or workflows: that stays in the engine;
- nobody owns the semantic model, or the client will not accept another
  service stack — stay with `metrics.yaml` directly.

## Topology and integration contract

```
client SQL source (dedicated READ-ONLY role)
        │ SQL
        ▼
Cube Core (internal network only)
  ├─ API :4000        REST/GraphQL + /cubejs-api/v1/load (signed JWT)
  ├─ SQL API :15432   Postgres wire protocol (separate SQL user/password)
  ├─ refresh worker   pre-aggregations
  └─ Cube Store       cache/persistent state — back it up
        │
        ├─► BI / client apps on the internal network
        │
        └─► thin metrics adapter (Go) ── GET ?metrica=<id>
                  │                        returns {"valor": <number>}
                  ▼
          scripts/metrics-report.py  (fonte: external-http, endpoint_secret)
```

### 1. Model in git, secrets from env

Put Cube's `cube.js` config and `model/` cubes/views under
`clients/<client>/semantic/` and mount that as `/cube/conf`. Models are
reviewed in git like every other client artifact; never let production edits
be made through Playground or an agent. Secrets (DB password, API secret, SQL
user/password) come from env names or `~/.secrets/` — never in the model files.

Use a **read-only** SQL role for Cube, scoped to the schemas the model needs.
Cube caches/pre-aggregates a copy of the queried data in Cube Store: record the
freshness target, cache retention and backup owner in the fieldbook. For
`data_class: sensitive`, the Cube stack and Cube Store stay in the client's
perimeter, like every other service.

### 2. Run Cube Core in production mode, internal only

Cube Core self-hosted is an API process + refresh worker + Cube Store, not one
container. Gate the service on the trigger; do not scaffold it for every
client.

- Pin the version/digest; set `CUBEJS_DEV_MODE=false` and run production mode.
- **Development mode is an authentication bypass**: with
  `CUBEJS_DEV_MODE=true` the REST/GraphQL APIs skip JWT verification, SQL
  accepts any credentials unless a password is set, and Playground exposes a
  token and can overwrite the model. It is for a developer laptop only —
  never a shared host, never a client deployment.
- Set `CUBEJS_API_SECRET`, the SQL user/password and the read-only DB
  credentials; keep 4000 and 15432 on the internal network (loopback/private
  address), never a public port or tunnel.
- Back up Cube Store and record its retention. If a model change alters a
  metric definition, bump/review it like an eval change.

### 3. Wire the existing report path through an adapter

`scripts/metrics-report.py` already reads `metrics.yaml` entries with
`fonte: external-http`: it makes a **GET** to the URL stored under
`endpoint_secret`, appending `?metrica=<id>`, and expects JSON with a numeric
`"valor"` field. Cube's REST load endpoint is different:
`POST /cubejs-api/v1/load` with a JSON query and a JWT signed with
`CUBEJS_API_SECRET`.

So integration is a **thin allow-listed adapter**, not a direct URL swap:

1. Run a small Go handler in the client's engine/ops surface (or internal
   sidecar) that maps metric ids to Cube measures/time dimensions.
2. It receives `GET /?metrica=<id>`, sends the corresponding Cube query with a
   short-lived JWT, and returns `{"valor": <number>}`.
3. Set `endpoint_secret` in `metrics.yaml` to the env variable holding the
   adapter URL. `metrics-report.py` sends no auth headers, so the adapter must
   be reachable only from the report runner/engine network; never expose a
   public generic SQL/Cube proxy.
4. Reject unknown metric ids and parse/validate the numeric result; do not
   return a fabricated value when Cube is down — the report should show the
   missing reading.

Example contract (one allow-listed metric):

```http
GET http://127.0.0.1:9400/?metrica=receita_mes

# adapter -> Cube Core
POST http://cube-api.internal:4000/cubejs-api/v1/load
Authorization: Bearer <jwt signed with CUBEJS_API_SECRET>
Content-Type: application/json

{"query":{"measures":["orders.revenue"],"timeDimensions":[{"dimension":"orders.created_at","granularity":"month"}]}}

# adapter -> metrics-report.py: exactly one number, never a Cube payload
{"valor": 1234.5}
```

Cube returns rows/columns in its `data` array; the adapter selects the single
metric cell, converts decimal strings to a finite number and maps unknown ids,
multiple rows or missing/non-finite cells to an explicit error (not `0`).

Only build the adapter when the client triggers Cube. Until then,
`metrics.yaml` direct `external-http`, `engine-runs` or `manual` remains the
contract; there is no `cube:` manifest slot.

### 4. Consumers

- **BI tools/apps:** query Cube SQL/REST/GraphQL inside the client's network;
  Cube's access rules handle row/tenant-level data access.
- **Client agents:** expose read-only metric queries through the tool/access
  plane (`docs/access-plane.md`), with per-consumer keys. Do not expose Cube's
  Playground or model-edit APIs to agents. The MCP server documented by Cube
  today is part of commercial Cube and includes model-edit/dashboard tools;
  self-hosted Cube Core should be treated as SQL/REST/GraphQL unless a pinned
  version documents a native read-only MCP endpoint — verify before promising.
- **Policy remains two places:** Cube's access rules constrain data access;
  they do not replace `clients/<client>/catalog/policy.yaml` or the engine's
  tool approvals. Record any delegated row-level rule in the fieldbook.

### 5. Check before handoff

- Compare one Cube result with a direct SQL query for the same period; record
  the expected value and the freshness window.
- Run `scripts/metrics-report.py clients/<client> --coletar` with the adapter
  configured, and confirm a Cube outage produces an explicit error, not zero.
- Confirm `CUBEJS_DEV_MODE=false`, internal-only ports, read-only DB role,
  model changes reviewed in git and Cube Store backup in place.

## What not to do

- Do not add Cube Core to `engines.json`, `knowledge.json` or the default
  stack, and do not use it as a document RAG/ontology store.
- Do not give it a write DB role or let it execute actions; actions and
  approvals stay in the engine.
- Do not treat a Cube dashboard/MCP model edit as source of truth; git stays
  the source of truth.
