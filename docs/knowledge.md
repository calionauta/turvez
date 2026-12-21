# Knowledge companion: one provider per client

Status: normative decision guide (2026-12-21). It adds **no runtime dependency**
to this repo; the machine-readable contract is `knowledge.json`, and
`scripts/knowledge-pick.sh` turns a client's facts into a recommendation.

Turvez owns the delivery spine, the execution engine and its gates. It does not
build an ontology, a graph database or a company-wide question-answering
product. For a client that needs more than document Q&A, the slot is filled by a
**knowledge companion** — never by a second engine and never by default.

```yaml
# clients/<client>/client.yaml
infra: operator        # operator | client (client perimeter); see requirements below
knowledge: none        # none | retrieval | foundry
```

- **One provider per client.** `foundry` and `retrieval` do not run together:
  two corpora and two answer paths diverge and double the eval surface.
- **`foundry` requires `runtime: dedicated`; a `sensitive` client also
  requires `infra: client`.** `TestClientManifests` reads these rules from
  `knowledge.json` and fails a shared stack or a sensitive declaration without
  the client-perimeter flag; the actual perimeter (own host or client cloud) is
  still recorded in the fieldbook.
- `knowledge:` is a capability slot, not an engine — never add it to
  `engines.json`. Credentials stay in `docs/nango.md` / the engine's accounts.

| Provider | What it is | Default when | Services |
| --- | --- | --- | --- |
| **`none`** | No knowledge provider; answer from the system of record or the automation | the ask is automation, not Q&A | 0 |
| **`retrieval`** | Route-then-read over the client's documents (`docs/retrieval.md`): Bleve lexical routing for identifiers, optional eval-gated hybrid/rerank inside Bleve, read the parent unit under a hard token budget, calibrated refusal | documents that do not fit one prompt, on any runtime, without an appliance | 0 beside the engine |
| **`foundry`** | Helix Foundry appliance: inbound sync + ontology + graph + Explorer/Analyst + MCP + RBAC | cross-source/ontology Q&A or a client team that explores data itself, on a dedicated host | 6+ |

## When the companion earns a place

Ask with `./scripts/knowledge-pick.sh <client>` (add `--documents`,
`--cross-source`, `--client-team`, `--ontology` to record the discovery facts).
It reads triggers and requirements from `knowledge.json`; a declared provider
is never overwritten, but flags that point elsewhere come back as
`declared_mismatch` for review. `foundry` is recommended only when at least one
of these is true and the client can take a dedicated stack:

- questions join **relational + SaaS + documents** by entity and need a citation
  to the source row or quote (contract + invoice + ticket + CRM);
- the client's **own team** wants to explore the graph and ask questions
  without an engineer in the loop (Explorer / Analyst);
- the deliverable is explicitly an **ontology / knowledge graph**, not a
  fixed-answer automation;
- there is a dedicated host or the client's own cloud, and the client accepts an
  incremental copy of the connected data in Foundry's stores.

**Not a trigger:** ordinary process automation; a handful of pages (use long
context / `retrieval`); a contract that forbids agent-written code at runtime
(`dagnats` — Foundry's Analyst is an LLM-driven agent); an operator who cannot
take six more services.

## Fallback: route-then-read stays the default

While no Foundry is installed, the `retrieval` provider is the fallback and the
default answer for documents: route-then-read, glossary first, parent as the
reading unit. The ladder in `docs/retrieval.md` is **eval-gated**: dense vectors
stay inside Bleve, and rewrite/rerank/PageIndex enter only when a 30-50 question
+ refusal eval shows the current rung misses. No separate vector database, no
second model service and no in-house graph/RAG build ahead of that evidence. For
heavy multi-hop or cross-source work, escalate to `foundry` instead of growing
`retrieval`.

## Installation and runbook

Verified at the source on **2026-12-21**: `github.com/helixdb/helix-foundry`
is active (created 2026-10-07, latest push 2026-12-21), Apache-2.0, version
**0.1.x**, Go backend + Next.js site; the local Compose stack runs `site`,
`foundry` (API + MCP + workers), `ontology-agent`, `storage` (SeaweedFS),
`mysql`, `helixdb`, `init-secrets`, an optional sample `acme-db`, and optional
Ollama. Ports 3000 (site), 8333 (uploads/storage), 8081 (MCP, loopback).

```bash
git clone https://github.com/helixdb/helix-foundry.git
cd helix-foundry
# AI: ANTHROPIC_API_KEY / OPENAI_API_KEY in local/.env, or Ollama / LM Studio /
# an OpenAI-compatible server (needs tool calling + a 64k context window).
docker compose up -d --wait
# open http://localhost:3000
```

- **Local is single-owner, no sign-in, 127.0.0.1 only.** Never expose it
  through a proxy, tunnel or port-forward. Multi-user RBAC/directory sync is
  Helix Cloud or the vendor's own-cloud/on-prem path — confirm availability,
  terms and (for `sensitive`) that the deployment is inside the client's
  perimeter before promising it. A dedicated host or the client's cloud is the
  only place the appliance runs for a client.
- **Secrets live in the Compose volumes**, sealed by the connector key the
  first start writes into the `secrets` volume. Back that volume up with the
  data: losing it makes every stored credential unreadable, and
  `docker compose down -v` deletes everything. Pin images by digest.
- Turn telemetry off (`FOUNDRY_TELEMETRY=off` / `DO_NOT_TRACK=1`) in
  `local/.env`; Slack only leaves through Helix if the connector is linked.
- **Read-only only.** Give Foundry read-only database roles and connectors;
  never write credentials, never let it execute actions in client systems.
  Actions, approvals and idempotency stay in the engine (`docs/client-spine.md`).
- It syncs a copy into its own S3/MySQL/HelixDB. Record the sync window, the
  retention/backup owner and the data-residency boundary in the fieldbook.
  For `data_class: sensitive`, declare `infra: client` and keep the appliance
  and its volumes on the client's infrastructure (own host or client cloud).

## Integration contract

- **MCP:** Foundry publishes `/mcp` on loopback port 8081. Create one agent
  key per consumer (Foundry enforces its own grants) and call it from the
  client's engine or agent through the access plane/tool path. Never share the
  owner token; never expose 8081 publicly.
- **AI path:** point Foundry at the turvez LLM gateway only if it can act as an
  OpenAI-compatible endpoint with tool calling and a 64k window — otherwise it
  uses the client's own provider key and the fieldbook records that exception
  (its model calls then sit outside `llm.complete` audit).
- **Policy:** Foundry's RBAC/grants are a second policy plane. `catalog/policy.yaml`
  and `client.yaml` remain the source of truth for what turvez may do; don't
  mirror Foundry's grants as if they were turvez's ceiling. Record the exception
  in the fieldbook when a client requires Foundry-side grants.
- **Quality gate:** run a 30-50 question golden set (with expected entities /
  citations and 5-10 refusals) before handoff and after data changes. No eval,
  no handoff.
- **Do not build the integration before the first client triggers it.** Until
  then, the glue is this contract, the manifest field and the picker script.

## Rejected: OpenFoundry (`Shamdon/openfoundry`)

Not adopted; recorded so the question is not re-litigated from a README.
Verified 2026-12-21: it is a **fork** of `u485349-coder/OpenFoundry`, created
2026-05-13 with its last commit the same day; its README describes a different
Go monorepo (42 microservices + React, Kubernetes/Helm/ArgoCD) and points at
`github.com/openfoundry/openfoundry-go`, which returns 404. Licence
**AGPL-3.0-only**; AI/agent runtime listed as under development; production
hardening in progress. Watch the upstream repository if an enterprise
data-platform ask appears; do not depend on the fork for a client.
