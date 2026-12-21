# Tooling: what each layer is for, and when it earns a place

`docs/access-plane.md` decides **what** the access plane is. This doc decides
**which piece** provides it, and — more usefully — when a piece is not worth
installing.

None of these is an engine. Each one sits around the client's engine — Executor
by default; Windmill / dagnats / Dagu by exception — as a credential, tool,
model, knowledge or metrics layer. Adding one never relocates the source of truth away
from git, and never becomes a second orchestrator.

Two rules keep this list honest:

1. **A tool enters by a trigger, not by being interesting.** Each row names the
   condition that would make it the right answer; before that condition exists
   it is a service to monitor with no traffic.
2. **Weight saved is usually negative.** The lighter answer is often "do nothing
   extra": a client with one or two static-key APIs needs `env/` + age, which
   already ships, not a broker.

Facts below were read at the source (vendor docs, licence files, repo) on
2026-11-07. Re-read them before buying; licence and self-host terms move. The
OpenConnector row and its substitution note were read on 2026-11-20. Executor,
Helix Foundry and OpenFoundry were re-read on 2026-12-21; the latest Executor
release then was 2.0.0-beta.96 (this repo pins beta.80).

## The table

| Tool | Licence | What it actually is | What it does not do | Enters when |
| --- | --- | --- | --- | --- |
| **Nango** | Elastic 2.0 (not OSI) | OAuth broker: 1,000+ provider configs, token refresh with a distributed lock, HTTP proxy, Connect UI, Agent Sessions (an MCP endpoint per tenant) | Model routing; it is not an LLM gateway | The credential must live outside the engine's accounts: a non-Executor engine, several agents on one connection, a policy ceiling/audit outside the engine, or the 1,000+ prebuilt configs. Already in `docs/nango.md` when chosen |
| **Corsair** | Apache-2.0 | TypeScript broker: ~300 provider plugins, REST-first SDK, multi-tenancy, per-tool permissions with approval, signed webhooks | Guarantee a documented refresh lock; its OAuth consent flow runs through the vendor's Hub | The ELv2 terms block a use, and a Node sidecar is acceptable. Closest drop-in for the Nango *role* |
| **OpenConnector** | OpenConnector License: Apache-2.0 plus a hosted-service clause (releases ≤ v1.9.4 are plain Apache-2.0) | Connector gateway for agents: curated catalog (1,756 provider directories, 1,654 with a proxy executor), API key / OAuth2 / custom credentials encrypted with AES-256-GCM and refreshed automatically, an embedded OAuth 2.1 authorization server (DCR, PKCE S256) for remote MCP, runtime tokens granting actions, proxies and connections independently, redacted run logs with idempotent replay, one binary on SQLite or Postgres, Helm with NetworkPolicy/HPA/PDB | Proxy an **arbitrary** endpoint: `/v1/proxy/:service` accepts a relative path only, enforces a 30 s budget, and returns `proxy_not_supported` when the provider ships no executor. It is a tool surface, not a URL broker | A client's agents need a **policy-scoped tool surface** more than a URL proxy, and the three tests in the substitution note pass |
| **ACI.dev** | Apache-2.0 | Python tool-calling platform: 600+ tools, per-user OAuth, natural-language permission boundaries, tool-use logging, and a **unified MCP server** (separate `aci-mcp` repo) plus a dev portal | Proxy arbitrary HTTP for a recipe — it executes *its* tools, not your URL; and it is not a workflow engine | The access plane wants a ready 600-tool catalog and an MCP surface, and running Python + Postgres/pgvector + portal is acceptable |
| **agentgateway** | Apache-2.0 | MCP/A2A data plane: CEL policy, credential injection on egress (CB4A model A), guardrails, OTel | OAuth consent and refresh — it injects from a vault, it does not obtain grants | **We host MCP servers ourselves** and need per-call policy plus injection |
| **Helix Foundry** | Apache-2.0 | Read-only knowledge companion (0.1.x; Go + Next.js): inbound sync/connectors, ontology agent, graph load, Explorer/Analyst with citations, MCP, RBAC; 6+ services incl. MySQL + HelixDB + object store (+ optional Ollama) | Not the engine (no actions/approvals); not a document-only index; single-owner local install by default; multi-user/RBAC needs its cloud or own-cloud/on-prem path — confirm before promising | Cross-source/ontology/cited Q&A or a client team exploring the graph itself, on `runtime: dedicated` (sensitive in the client perimeter); one provider per client — `knowledge: foundry`, `docs/knowledge.md`. Never automatic/default |
| **OpenFoundry** (`Shamdon/openfoundry`) | AGPL-3.0-only | Stale fork of `u485349-coder/OpenFoundry`: 42 Go microservices + React, Kubernetes/Helm/ArgoCD; README points at `openfoundry/openfoundry-go` (404); last commit 2026-05-13 | A lean dependency: heavy, stale, AGPL, production hardening unfinished | **Rejected** — upstream watch only; never a client dependency (`docs/knowledge.md`) |
| **Executor** | MIT | **Default engine** since 2.0: per-app/user accounts, secrets + OAuth2 providers, host allowlist + request placement, `provider.many()` + `accountRouter`, per-tool approvals, durable workflows, one MCP endpoint with scoped OAuth connections; 1 container + embedded DB; upstream 2.0.0-beta.96 (2026-12-21; repo pins beta.80) | Stay out of the source of truth; not a broker for a non-Executor engine; no 1,000+ prebuilt provider configs | Already the default engine (`engines.json`) — its own accounts are the default; a broker only for the triggers in `docs/access-plane.md` |
| **Bifrost** | Apache-2.0 | LLM gateway: provider unification, failover, semantic cache, virtual keys and budgets | SaaS credentials; it is the model path, not the tool path | The LLM key is **ours** (resale/budget per end user) or failover has an SLA |
| **Cube Core** | Apache-2.0 default (repo dual Apache-2.0/MIT) | Headless metrics semantic layer (`v1.8.45`, verified 2026-12-21): metrics/dimensions/joins/access rules as code; SQL/REST/GraphQL; pre-aggregation cache (Cube Store); self-host API + refresh worker + Cube Store; commercial Cube adds dashboards/MCP/agents | Not an engine or tool broker; not document RAG/ontology (`docs/knowledge.md`); no built-in knowledge answers; self-host has no verified native read-only MCP; REST is POST + JWT while `metrics-report.py` needs a GET adapter | A client has a SQL source and governed metrics shared across 2+ consumers (BI/apps/agents) or many dimensions; opt-in per client, read-only DB role, model in `clients/<c>/semantic/`, adapter for `metrics-report.py` — `docs/cube.md`. Never default |
| **OpenBao** | MPL-2.0 | Secrets service: KV, dynamic DB credentials, PKI, audit devices, leases | At-rest encryption for a repo; it is stateful and must be unsealed | 3+ operators touching client secrets, a regulated client demanding an access audit trail, or agentgateway's vault |
| **Agent Substrate** (substrate) | Apache-2.0 | A Kubernetes runtime for *untrusted agent processes*: gVisor or Cloud Hypervisor per actor, SPIFFE identity, default-deny egress with a credential-injecting gateway, and snapshot/resume so mostly-idle actors multiplex 10-30× onto a small pool | Host durable workflows (it has no scheduler, retries, approvals or run history — that is the engine); run our own trusted Go binaries (it refuses plain containers by design); replace a broker or a vault | We host **third-party or model-written code** that must be isolated per client — not for running `cmd/worker`, the Windmill worker, or the engine itself |
| **GoAI** | dependency | The only model path: one Go interface over providers, in-process | Anything above a single call — no queue, no budget | Never a decision: it is already the transport behind `llm.complete` |

## Why the answer today is "Executor's own accounts, and nothing new"

- **The default engine's accounts fill the role.** Executor 2.0 (upstream
  beta.96, 2026-12-21; repo pins beta.80) has provider secrets + OAuth2,
  user/app accounts, `provider.many()` + `accountRouter`, host allowlist +
  request placement, per-tool approvals, and MCP endpoints with scoped OAuth
  connections. For an Executor client a broker is a second service holding the
  same tokens for no added control.
- **A broker is a trigger, not a default.** Choose Nango when the engine is not
  Executor, the credential must live in a store separate from execution, several
  agents share one connection under a policy ceiling/audit outside the engine,
  or the 1,000+ prebuilt provider configs materially shorten onboarding
  (`docs/access-plane.md`, `docs/nango.md`).
- **The client owns the LLM key.** That deletes three quarters of Bifrost's
  value (virtual keys, per-client budget, billing) and leaves provider
  unification, which GoAI already does in-process.
- **There is no MCP traffic between processes yet.** agentgateway has nothing to
  police until we serve MCP servers we wrote; Genkit runs the agent inside our
  service and calls tools over HTTP.
- **A vault would add a failure domain.** `internal/secret/age.go` decrypts at
  worker start and never asks again. OpenBao sealed means every automation of
  every client stops, to solve audit and dynamic credentials we do not yet need.
- **Knowledge is a capability, not another engine.** Documents → route-then-read
  (`knowledge: retrieval`); cross-source/ontology/cited Q&A or a client team
  exploring, on a dedicated host → `knowledge: foundry` (Helix Foundry read-only
  appliance; install/runbook and contract in `docs/knowledge.md`). One provider
  per client. OpenFoundry is rejected: stale fork, AGPL, 404 upstream link.
- **Cube Core is a metrics layer, not a knowledge provider.** It enters only
  when governed SQL metrics are shared by 2+ consumers (BI/apps/agents) or the
  model has many dimensions; the model lives in `clients/<c>/semantic/`, DB
  access is read-only, and `metrics-report.py` needs a thin GET adapter to
  Cube's POST load API (`docs/cube.md`). Not installed or scaffolded by default.

## Four substitutions worth knowing

**Corsair instead of Nango** — same role, Apache-2.0, REST + MCP + approvals.
The cost is a Node sidecar and an OAuth consent flow through the vendor's Hub.
The open question to test before adopting: **concurrent refresh**. Fire ten
parallel calls with an expired token and see whether the rotating refresh
survives; if it does not, a mutex in front of it is your code, not theirs.
Switch the adapter, not the ceiling (docs/access-plane.md §8).

**OpenConnector instead of Nango** — the closest same-role competitor, and the
one most likely to be mistaken for a drop-in. It is not: it inverts the unit of
execution. Nango proxies a URL you choose; OpenConnector runs an Action from a
catalog it ships. That inversion is the whole decision.

| | Nango | OpenConnector |
| --- | --- | --- |
| Unit of execution | relative URL + `Connection-Id` | catalog action id |
| Coverage | any endpoint of a configured provider | the providers and endpoints it ships; absolute URLs rejected, 30 s per request |
| Per-agent policy | none; Agent Sessions are per tenant | built in: runtime tokens that grant actions, proxies and connections independently and only ever *narrow* the deployment policy |
| MCP | an endpoint per tenant | an authorization server for remote MCP clients, with dynamic registration and revocable scoped tokens |
| Deploy | `nango-server` + Postgres + Redis (the self-host image is `nango-server:hosted`) | one binary, SQLite or Postgres, Helm chart, or Cloudflare Workers + D1 + R2 |
| Concurrent refresh | distributed lock, at scale, for years | automatic and documented as shared across waiters, but **no documented lock**; the docs never claim one |

Where it wins, it wins on our own stated defaults: `docs/access-plane.md` §1
puts the broker inside the client's perimeter, and this is the only candidate in
the table that self-hosts as one container with no Redis while giving the agent
a token narrower than the deployment's ceiling. Where it loses, it loses the
contract — a recipe calling an endpoint the catalog does not ship gets
`proxy_not_supported`, and the 30 s budget rules out the slow synchronous jobs
some clients already ask for.

Three tests before it can enter, in the order that decides:

1. **Arbitrary endpoint.** `POST /v1/proxy/:service` against a path no shipped
   executor models, and against a provider with no executor at all. If both
   fail, it never takes the proxy role, whatever else it does well.
2. **Concurrent refresh.** Ten parallel calls with an expired rotating token.
   Same test as Corsair, same consequence: if it does not survive, the mutex is
   our code, not theirs.
3. **Licence floor.** Pinning at a ≤ v1.9.4 plain-Apache release is legal and
   untracked — it freezes the catalog and the security fixes with it. A
   client-hosted plane there must say so in the fieldbook.

Verdict today: **P2 for the access plane, never for the credential layer.** The
recipes call `Connection-Id` + URL, and that is Nango's shape. Switch the
adapter, not the ceiling — but do not build the adapter until one of those three
tests says a second backend is real.

**Go instead of a broker** — for one or two OAuth providers, `golang.org/x/oauth2`
plus a `pg_advisory_lock` around the refresh is ~100 lines, no service, no
licence. The broker earns its place at three or more providers, or the moment a
client's agent needs a per-tenant tool surface.

**ACI.dev instead of building the tool catalog** — ACI is the Apache-2.0 answer
to the question "what if the agent's tools were a product instead of a table in
my backend": 600+ tool integrations, per-end-user OAuth, permission boundaries
in natural language, tool-use logs, and a unified MCP server. It is the closest
open-source peer to Composio, and it is *not* the same layer as the others in
this table:

| ACI compares to | Same | Different |
| --- | --- | --- |
| **Composio** | tool-calling platform, hundreds of integrations, per-user auth | ACI is Apache-2.0 end to end; Composio's self-host is an enterprise arrangement |
| **Nango** | per-tenant OAuth storage and a tool surface for agents (Agent Sessions) | Nango is a *proxy*: recipes call `Connection-Id` + URL. ACI *executes* named tools server-side, so a dagnats recipe would call an ACI endpoint instead of the SaaS API |
| **Corsair** | Apache-2.0, per-tool permissions | Corsair is a TS SDK you embed; ACI is a Python platform with its own portal and MCP server |
| **agentgateway / MCPHub / Docker MCP Gateway** | an MCP endpoint for agents | those proxy MCP servers you already have; ACI ships the catalog and the server |
| **Executor** | accounts per app, approvals | Executor is an app host with a UI; ACI is tool-calling infrastructure with no durable orchestration |

Cost of adopting it: Python + FastAPI, Postgres with pgvector, a portal
container, and a KMS-backed encryption key (LocalStack stands in for AWS KMS in
the dev compose). PropelAuth appears in the portal flow, and the repo ships a
`propelauth_mock` service so a local stack runs without a commercial account.
For turvez it is a **P3 adapter candidate for the access plane**, not a
replacement for the credential layer recipes already use.

## Substrate: read closely, because the shape is appealing and wrong here

`agent-substrate/substrate` (Apache-2.0, 1.0) reads like an answer to "how do I
run a turvez per client". It is not — and the reason is worth writing down
before somebody proposes it again.

**What it is.** A Kubernetes control plane that maps many *actors* (stateful,
mostly-idle workloads) onto a few warm *workers*. Each actor runs in its own
gVisor sandbox or Cloud Hypervisor microVM, with a SPIFFE cert, default-deny
networking, and an egress gateway that injects credentials *outside* the
sandbox. Idle actors are snapshotted out of memory and resumed in <500 ms, which
is what buys the 10-30× density.

**What that is not.** It runs **processes inside sandboxes**. It has no
scheduler, no retries, no run history, no approval step, no trigger. Those are
the engine's job here (`docs/client-spine.md`), and Substrate says so itself —
it is "a low-opinion runtime, not an agent SDK". Adopting it does not remove
Windmill, dagnats or Dagu; it adds a cluster in front of whatever already runs.

**Four places it would be the wrong tool:**

| Attempt | Why it fails |
| --- | --- |
| Run the dagnats worker as an actor | The worker is *our* trusted Go binary on `distroless`, one container per client. It refuses plain containers, so this means gVisor overhead for a process that already has the smallest possible surface — and the worker needs durable JetStream state, which snapshot/resume does not provide |
| Run a Windmill worker as an actor | Windmill already multiplexes; its workers are stateless consumers of a Postgres job queue. Nesting that inside a snapshotting runtime adds a control plane and removes nothing |
| Isolation per client | `client.yaml` + `runtime: dedicated` + a host is the current answer, and `scripts/extract-client.py` already prints the cutover. Substrate would be a second isolation mechanism beside the one the gates read — exactly the duplication the repo refuses |
| Solve the no-API problem | A sandbox with a browser does not make a signed request replayable. That is `docs/traffic-capture.md`, and the answer there is "not an automation" |

**Where it *would* earn a place** — the trigger, stated so it is checkable
later: we start hosting code we did not write and cannot review, per client. That
means model-generated scripts executed on a client's behalf, or third-party
agent packages from their marketplace, where a prompt injection has to be
contained by something stronger than a Go handler. Then the useful part is not
the density (we do not run millions of agents); it is the **egress gateway**:
an actor never holds a client's credential, and the gateway injects it into
approved outbound requests. That is the same idea as the Nango proxy
(`docs/nango.md`), one layer lower — which is also why it belongs in this table
as a *possible* peer to the broker, not as the foundation.

**The cost if adopted today:** a Kubernetes cluster, kind-of-Kubernetes
knowledge on call, gVisor or KVM availability (`upgrade-e2e` needs nested
virtualisation), and two gateways to reason about. For a runtime whose worst
failure is "the 3am cron did not fire", that is more moving parts than it
solves.

**Re-read the claim before trusting it:** the density numbers come from a demo
of ~250 stateful actors on 8 pods; our per-client footprint is one container and
one Postgres. A benchmark for the wrong workload is not evidence.

## Adoption order if the product grows

```
age (have)  →  Executor native accounts (default engine)
            →  Nango per client (trigger only)  →  grants + audit (P2)
            →  adapter when a second backend exists (P3)
            →  agentgateway, only with self-hosted MCP servers
            →  OpenBao, only with an operator team or a regulated client
            →  Helix Foundry, only via knowledge: foundry (docs/knowledge.md)
            →  Cube Core, only for shared SQL metrics (docs/cube.md)
```

Bifrost is not on the path: it appears only if the LLM key becomes ours.
Executor is where a client starts, not an add-on: its native accounts mean a
broker is not the next step by reflex. Substrate is not on the path either: it
enters **below** the access plane and only when we host code we did not write —
a sandbox is not a scheduler, and a gateway is not a broker. Helix Foundry and
OpenFoundry are evaluated in `docs/knowledge.md` (the latter rejected).

## The test for any future addition

1. Which **plane** does it serve — control, execution, or access?
2. Which **existing** piece does it replace? (If none, it is additive weight.)
3. Where does the **source of truth** move to? (If it is not still git, no.)
4. What happens to **N-1 clients** the day it is down?
5. Does it make the **security review** easier to answer, not just the demo?
