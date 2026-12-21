# Decision tree: where does this automation belong?

Q0 first: which repo am I in? `go.mod` only = template (public, no real
clients — refuse, point to turvez-ops via docs/ops-repo.md). `TURVEZ_PIN`
only = ops repo (private, any client OK).

Q0.5: which engine is this client on? Read `clients/<client>/client.yaml`.
`engine: executor` (the default) → `automation/executor/apps/<app>/`, see
`references/executor.md`. `engine: windmill` → `references/windmill.md`.
`engine: dagnats` → the levels below. `engine: dagu` → level 2 only.
The **default is `executor`** (`engines.json`), but the manifest always wins. What
moves a client off the default, per `docs/client-spine.md#choosing-the-engine`:
the contract forbids agent-written code at runtime → `dagnats`; someone else
operates a form/dashboard, or step replay is a requirement → `windmill`; the work
is a recurrent shell job → `dagu`. **Credential is a separate layer**: a broker
(Nango) is added only when the credential must live outside the runtime (a
non-Executor engine, several agents sharing one connection, or a policy
ceiling/audit outside the engine), never because an engine was chosen; the
default engine holds its own accounts. **Knowledge is a separate capability**:
`knowledge:` in client.yaml is `none` (default), `retrieval` or `foundry`
(`docs/knowledge.md`). If the client has no manifest, run that decision first
and write the answer down.

Q0.6: is this client on the right host? `./scripts/verify-isolation.sh <client>`
prints what `runtime:`/`target:` actually say. Ships `shared` but the client
needs its own box → `./scripts/extract-client.py <client>` packages the move
(read-only; it prints commands, you run them). Never answer "is it isolated?"
from memory — those fields were once written and never read.

Q0.7: engine change requested? dagnats → Windmill has a converter
(`scripts/convert-to-windmill.py <client>`, skeleton + explicit TODOs, lands in
`converted-windmill/`). The reverse has none. Never migrate unasked, and never
run both engines for one client.

## How to ask — the interview protocol (applies to every Q below)

The tree is deterministic: **read first, ask second, recommend always, record
the answer.** The questions below are the agent's own checklist; most of them
are answered from the repo, not from the operator.

1. **Read before asking.** `client.yaml` (engine, runtime, target), the
   fieldbook §1-3, the existing `automation/`, `env/*.example`, `engines.json`,
   `naming.json`, `.github/dependabot.yml`, `go.mod`. A fact that is written
   down is never a question — asking for it teaches the operator to distrust
   the tree.
2. **Ask only what flips a branch.** A question is allowed only when two
   answers lead to different paths (engine, level, capability, host, library).
   At most **3 questions per decision**, one at a time, never a form.
3. **Every question carries the recommendation.** Format: the question, then
   `recommended: <option> — <one-line why>`, then the closed options. The
   operator may answer `default`; that settles it. "What do you think?" is not
   a question the tree asks.
4. **Closed answers only:** yes/no, one of the listed options, or a name
   (client id, engine, Nango provider slug). If the answer needs an essay, the
   question was wrong — pick the default and proceed.
5. **Stop rule.** After 3 questions without a clear branch, take the
   recommendation, say the assumption in one line, proceed, and record it. Do
   not loop, and do not ask the same question in different words.
6. **Determinism.** The same facts must select the same branch, every run. A
   recorded decision is re-opened only when a fact changes (new engine, new
   host, new scale), and then the change is named out loud.
7. **Record where the next run reads it** — `engine:`, `runtime:`,
   `target:` in `client.yaml`; the why in the fieldbook (`clients/<client>/README.md`).
   An unwritten decision is re-asked forever; `runtime` was written and never
   read until the contract test started failing clients for it.

**Libraries** are part of the same interview (Q1.6): the choice is
stdlib → a dependency already in `go.mod` → an approved capability (goai,
Nango, Genkit) → a **new dependency, proposed and confirmed**. Never install
one silently. Version policy: `go.mod` pins, Dependabot keeps it current — no
`go get -u` inside a build.

**Defaults at a glance** — start here, and let an interview fact move exactly
one row. This is what makes two runs on the same repo agree.

| Decision | Default | The fact that moves it |
|---|---|---|
| Engine | `executor` | contract forbids agent-written code at runtime / needs typed tasks proven before a run → `dagnats`; someone else operates a form or dashboard, or step replay is required → `windmill`; a script-shaped recurrent shell job → level 2 `dagu` |
| Credential layer | none (Executor holds its own accounts) | a non-Executor engine, several agents on one connection, or a policy ceiling/audit outside the engine → broker (`nango`), per `docs/access-plane.md` |
| Knowledge provider | `none` (answer at the source / in the engine) | documents that fit no prompt → `retrieval` (route-then-read fallback); cross-source/ontology/cited Q&A or a client team exploring + `runtime: dedicated` → `foundry` (plus `infra: client` for sensitive), which replaces `retrieval` (never both) — `docs/knowledge.md` |
| Deployment | profile B (managed, shared) | regulation/residency, client-owned infra, noisy neighbour, per-client upgrade window → dedicated host |
| One-off code | level 1 sandbox, zero residue | it recurs → level 2; it needs replay/UI → level 3 |
| Answer over data | system of record at the source (engine accounts; Nango only when a broker is chosen) | documents that don't fit one prompt → route-then-read (`knowledge: retrieval`); cross-source/ontology/cited Q&A + dedicated host → `knowledge: foundry` (plus `infra: client` for sensitive; replaces `retrieval`, never both; `docs/knowledge.md`) |
| Metrics semantics | report at the source via `metrics.yaml` (external-http, engine-runs, manual) | 2+ consumers share governed metrics over a SQL source or dimensions multiply → opt-in Cube Core architecture (`docs/cube.md`), read-only role, adapter to report GET contract; never default |
| Model call | `llm.complete` (goai) | a human watches a loop → Genkit; nobody watching → recipe |
| Data only on a page (no API) | `read`, then capture (`mitmproxy`/`flow`) to find the endpoint | signed/challenged → browser in an engine node that can run it (Executor app, Windmill Go node); no HTTP to replay at all → not an automation (`docs/traffic-capture.md`); never a dagnats recipe (Q1.7) |
| Library | stdlib → `go.mod` → approved capability | none of those fit → propose a new dependency, confirm, then pin |

## Q0.8 — is the ask "answer questions over our data"?

**Provider slot first** (`knowledge:` in client.yaml; `docs/knowledge.md`,
`knowledge.json`): like the credential layer, it is a capability, never an
engine, and one provider per client. Default `none` (answer at the source or in
the engine). Documents that fit no prompt → `knowledge: retrieval` (the
route-then-read playbook below — the fallback). Cross-source / ontology /
cited Q&A, or a client team that wants to explore the graph itself, on a
**dedicated** host → `knowledge: foundry` (Helix Foundry, read-only appliance,
never alongside `retrieval`; for `data_class: sensitive` also requires
`infra: client`, enforced from `knowledge.json`; install/runbook in
`docs/knowledge.md`). Decide with
`./scripts/knowledge-pick.sh <client> [--documents|--cross-source|--client-team|--ontology]`
(requirement gaps and manifest/trigger mismatch are reported, never auto-edited)
and record the reason in the fieldbook.

Ask in order; stop at the first branch that answers. Full playbook:
`references/retrieval.md`, rationale `docs/retrieval.md`.

1. **System of record** (CRM, ERP, ticketing, wiki with an API) → a tool call
   at the source: the engine's own accounts (Executor dashboard) or, when a
   broker is chosen, Nango's fixed HTTP proxy in a recipe/flow. MCP only when
   an agent must choose tools (Q1.5). Do not index a stale copy.
2. **A handful of pages that fit one prompt** → **CAG** (cache-augmented
   generation): long context in a stable prefix, KV cache precomputed once and
   reused, not re-read per query. Valid only while the corpus holds still —
   version the cache by corpus digest and rebuild on change.
3. **Documents** → **route-then-read**:
   - classify the query first: identifiers → BM25 lexical only; natural language
     → BM25 + small dense hybrid (RRF over units) with an optional cross-encoder
     rerank of units;
   - the **routing unit** is a chunk (~256-512 tokens, 50-100 overlap) that
     remembers its parent section/chapter; the **reading unit** is the parent,
     not the chunk and not the whole chapter;
   - expand with the glossary → OpenWN-PT → FastText only behind an eval;
   - dedupe by `doc_id:unit_id`;
     caps: 0 rewrites by default, or 1 cached rewrite with a fallback to the
     original query; hybrid candidate cap 25-50; reranker batch + timeout +
     BM25 fallback;
   - hard token budget with the target tokenizer + output reserve; a cutoff
     calibrated per model (never a copied 0.35) chooses read vs the explicit
     "not found" answer; no cloud call when nothing passes;
   - eval 30-50 questions + 5-10 refusals; add vectors inside Bleve only when
     lexical + synonyms measurably miss.
   - **Long, hierarchical documents asking for multi-hop or exact-page
     traceability**: PageIndex (tree index + LLM traversal, vectorless, MIT) is
     an **eval-gated alternative** to the chunk route — not a default. Run the
     same cases over both; adopt only if it beats the chunk route on accuracy on
     the kinds of question the client actually asks.
4. **Synthesis across more than fits one context** → hierarchy/map-reduce
   (including the PageIndex tree alternative above), or vectors; not a bigger
   prompt.
5. **Open-domain, paraphrase-heavy, cross-lingual** → semantic retrieval is the
   right tool; still gate it with the eval.

"Bounded, not immune": measure worst-case tokens, reranker p95 and false
refusals. A vector DB is never the first answer, and "top 5" is not a limit.
A chapter is not the only index unit for long documents; top-5 snippets is not
the reading unit when the parent section fits the budget.

Then, **for a dagnats client only**, ask the levels below in order. First
"yes" wins. Full rationale: `docs/script-execution.md`. A Windmill client stops
at `references/windmill.md` — the level questions are dagnats-shaped.

## Q1.5 — agent loop gate

Does it need an agent that loops with tools (shell, files, browser) until
done? → **not** a recipe, **not** Dagu level 2. Split it by who is waiting:

- **A human is watching this request finish** (review/rewrite, triage with a
  short read-only toolset, extraction with a critic, a bounded RAG answer):
  that is an **agent-loop capability** — a Genkit flow in a Go service, with
  goai as the only model path and Nango for tools (`docs/genkit.md`). Bounded
  (`MaxIterations`, `MaxRunDuration`), escalates to a human instead of
  deciding alone. Build it with the scaffold, not from a blank file:
  `./scripts/new-agent-service.sh <client>` (plan) then `--apply --provider <slug>`,
  then the pinned `go get` the scaffold prints, in review — the commands are
  in `docs/genkit.md#install-and-scaffold-when-q15-says-yes`.
- **Nobody is watching, or it must survive a restart**: a new platform
  decision (Dagu 2.x `llm.*`/`harness.run`/agent DAGs, or a dedicated
  harness). Why: `docs/writing-recipes.md` → "Why AgentLoop/planner stay
  upstream-only".

Either way the durable consequence is a **run in the client's engine**
(dagnats `run start` / Windmill flow, idempotency key from the request) —
Genkit is a capability, never a third engine, and the engine count stays one.
If the loop needs a **browser** as a tool, that tool is `agent-browser mcp` and
its rules are `docs/browser.md` (Q1.7).

## Q1.7 — is the data only on a page with no API?

A supplier portal, a price table, a regulator's page: no API, and the client
will not get one. Answer in order, stop at the first that works. The goal is to
make the browser disappear; details and safety flags in `docs/browser.md`.

1. **`agent-browser read <url>`** — plain HTTPS, **no browser**, returns
   markdown (`.md` sibling, nearest `llms.txt`). Confirm as a level 1 one-off,
   then a **Windmill Go node** if it recurs. Not a recipe: no markdown handler.
2. **Capture the traffic, when the target is an app and not a page** —
   `mitmdump` → HAR, read with the same routing decision as `flow` below. Ten
   minutes answers "does it have an endpoint" without scripting a login. The
   probe and its refusal boundary: `docs/traffic-capture.md`.
3. **`--capture flow` → `flow save` → `flow run`** — record the clicks once.
   The run tries direct HTTP first; if that tier answers, the site *has* an
   endpoint → write it as `http.request`/a Go node and delete the browser from
   the runtime. `drifted`/`unverified` = the shape moved; re-save.
4. **Neither works** (SSR-only, signed requests, bot challenge, login+session):
   the browser stays, as a **Windmill Go node** that execs the CLI in a worker
   image with the binary plus Chrome or Lightpanda. **Never a dagnats
   recipe** — `distroless` worker, JSON recipes over 12 handlers, no arbitrary
   exec.

Two rules that decide most cases before any command runs: an undocumented JSON
endpoint behind the page is the normal outcome (answer 4), and a second path to
data the repo already has is the same failure as a second orchestrator.

**Where this stops being automation.** When the logic lives in a client binary
that cannot be replayed as HTTP — a phone app, a signed request, a firmware
protocol — the answer is not a deeper tool. `docs/traffic-capture.md` names the
REA / Frida / Ghidra / binwalk pipeline and says why it has no home here, and
which of the four answers above to take instead.

**Not our agent?** If the agent belongs to the client and calls the tools we
authenticated, the question stops being "which engine runs the loop" and becomes
"what may it call": that is the **access plane** — `access:` in `client.yaml`,
a ceiling in `catalog/policy.yaml`, one broker per client by default
(`docs/access-plane.md`). It is a layer, like Nango, never a second engine.

## Q1.6 — is the ask "a library / new dependency"?

Ask in order; the first `yes` wins, and it is the whole answer.

1. **Stdlib does it** → stdlib. No dependency for `net/http`, `encoding/json`,
   `log`.
2. **Already in `go.mod`** → use it. No review, no new pin.
3. **An approved capability** → goai (the only model path), Nango (credentials
   and SaaS tools), Genkit (a human-watched loop, `docs/genkit.md`, scaffold
   `scripts/new-agent-service.sh`). Use the capability's own seam; never
   re-implement it beside itself.
4. **Something new** → propose, don't install: name, version, why the three
   above cannot do it, and what removing it costs. The operator confirms; then
   `go.mod` pins it and Dependabot keeps it current. Never `go get -u` in a
   build.

Refuse a dependency that adds a **second** path to something the repo already
owns: a provider SDK beside goai, a retry/queue library beside the engine, an
HTTP client beside `http.request`, an approval system beside the engine's
native one. A library that saves five lines is a no.

## Level 0 — dagnats recipe

Q: fits the 12 handlers (`http.request`, `transform.json`, `condition`,
`map`, `delay`, `notify.*`, `request.approval`, `llm.complete`, `dlq.check`)?
Yes → write `clients/<client>/automation/dagnats/*.json`, `validate` + `go test`, propose `register`.
On a Windmill client the same 12 shapes are flow steps (`docs/migrate-to-windmill.md`
has the mapping); do not add a dagnats recipe to a Windmill client.
Ex.: HubSpot deal → Slack + Notion; invoice VIP split; refund with 48h approval gate.

## Level 1 — sandbox one-off (zero residue)

Q: code that runs once (LLM-generated parser, CSV cleanup, API probe)?
Yes → read it, `cp` into repo, `./scripts/sandbox-run.sh --allow-net=off ./scratch-x.py`,
delete after. Never enters a recipe. Details: `docs/sandbox-policy.md`.

## Level 2 — Dagu ad-hoc (recurrent, still script-shaped)

Q: recurrent command the client already has (SSH backup, `deploy.sh`,
`python relatorio.py`, `ffmpeg`, `kubectl`)?
Yes → Dagu YAML in the dags dir (source in the client's private repo):
`dagu validate x.yaml` → `dagu start x.yaml` (test, once) →
`dagu start-all --dags <dags-dir>` (scheduler + UI :8080).
`--dags` belongs to `start-all`/`server`/`scheduler`, not to `dagu start`.
Secrets in host env, never YAML. No repo changes here.
Dagu is GPLv3 (v2.x, verified v2.22.2): separate binary only, never copy
code into this repo; SSO/RBAC/audit are paid.

Do not run Dagu for a client that already has dagnats recipes, and do not
move an LLM/approval job into Dagu "because it is easier there" — that is
two orchestrators for one client. Pick one (full rule:
`docs/script-execution.md` → "Competition signal").

## Level 3 — Windmill migration (product surface)

Before choosing, the one-line rule: **one orchestrator per client**. Windmill
wins when the client needs UI/forms/apps, replay from a step, test-one-step, or
code steps in Go and accepts Postgres + AGPL/EE governance. n8n wins
for 400+ SaaS nodes and a visual builder, at the cost of weight and the SUL
license. Dagu wins for script-shaped recurrent jobs and step retry. dagnats
stays for typed contracts, native approvals, no arbitrary code, git-first and
a single binary.

OAuth for many SaaS APIs is a **layer**, not an orchestrator: Nango
(per-client broker, ELv2; documented self-host is Enterprise) exposes an HTTP proxy that dagnats or Windmill can call.
Never put raw OAuth tokens in Windmill variables or dagnats recipes.
Where the broker runs is `access.plane`, not `runtime` (docs/access-plane.md):
client-hosted by default and mandatory for `data_class: sensitive`; a shared
broker on the consultancy host is an explicit pilot (`--shared`, `normal` only).
Guide: `docs/nango.md`; agent patterns: `references/nango.md`; checklist: `references/auth-layers.md`.
Windmill free has no native critical alerts; alert from a flow step (HTTP or
SMTP) plus an external dead-man switch. Rules and test gate: `references/windmill.md`.


Q: needs generated UI/forms, integration catalog, team-facing apps?
Yes → per-client migration (`docs/migrate-to-windmill.md` +
`docs/isolating-a-client.md`). Levels 2 and 3 are alternatives —
never operate both for the same client.

## Testing the tree

The tree ships operator scenarios and a deterministic transcript grader:
`skills/turvez/evals/README.md`. CI runs
`python3 scripts/decision-eval.py --check --self-test` (fixtures against
`engines.json` and real artifacts, plus the grader's own red proof). A model
run is local: produce a transcript with any agent, then `--grade` it. The
grader checks the branch, the question budget, the recommendation on every
question, the facts that must not be re-asked, and the recorded decision.
