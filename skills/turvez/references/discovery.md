# Discovery: who to ask, with what, and what comes out

Load this **before** `client-intake.md` whenever the question is "what should we
propose?", not "build this now". `client-intake.md` is a 2-question unblock for a
build that is already decided; this is the layer above it.

The turvez does not live in this repo as code, and should not: discovery is
judgement, and the instrument for collecting it is **degustia**
(`modo=processo`, a 32-question deterministic interview that emits
`processo.json`). Degustia is a separate checkout and an optional dependency —
`modo=diagnostico` is a different job (it prescribes tools; this repo builds
automations).

## The trap this page exists to prevent

The layer above the recipe is where the turvez used to point at skills it did
not have (`discover`, `who-decides`, `scope`). An agent that reads "load those
skills" and finds nothing either invents a method or refuses to work. Neither
is right. The honest answer is this table.

## Which instrument, for whom

Interview **separately and in parallel** when you can. A shared session anchors
everyone on the first account given, and the second person then qualifies rather
than contradicts (anchoring + vocabulary). The exception is one deliberate group
session at the end, where the "wait, that is not what happens on our side"
moment is exactly what you are paying for.

| Order | Who | Instrument | What it produces |
|---|---|---|---|
| 1 | Operators of the work (2-3) | degustia `modo=processo`, one each | the real path, incl. what they fixed themselves |
| 2 | Adjacent function receiving the output | degustia `modo=processo` | what arrives wrong, and what they silently correct |
| 3 | IT | `references/proposal-questions.md` T1–T4 | what is integrable, where the data lives, who grants access |
| 4 | Governance / legal | `references/proposal-questions.md` G1–G3 | what must not happen without a human |
| 5 | Leadership | `references/proposal-questions.md` L1–L2, against the written record | constraints, budgets, decisions |
| 6 | All of them | one facilitated session | the divergences, reported not resolved |

The instrument for audiences 3–5 is a fixed file, not a prompt: an agent asked
to "generate questions for this client" forgets the one that mattered and
invents targets nobody measured. Answers land per client in
`clients/<client>/discovery/perguntas.yaml`, and
`./scripts/check-client-artifacts.sh --perguntas` refuses a client whose
**blocking** questions are still open. Load that file before writing a proposal;
this page is about discovery, that one is about whether the engagement is even
possible.

Why not one form for all six: the degustia questionnaire is written in the
first person of the person who owns the pain ("what task do *you* do on
automatic"), and its `travas`/`errar_custa` options are about the cost of error
*to the person doing the work*. IT and governance are not that person. The
instrument would collect confident answers to the wrong questions.

## What the questionnaire already covers, and what it does not

Covered by `processo.json` (deterministic, no LLM): steps, tools per step, who
approves, frequency, time per run, error rate, what error costs, what they
already pay, what they tried, what blocks them.

Not covered — ask these yourself, they never come out of a form:

- **Integrability.** Which systems have an API, which key, which owner. For IT.
- **The system limit.** "What must not go wrong when a system does this with
  nobody checking first?" The questionnaire now asks this of `contexto: empresa`
  (`governanca_limite` → `processo.json#governanca.limite_do_sistema`), but only
  for the person who owns the pain — governance has a different answer.
- **The decision criterion.** "Is the data in the base?" — which base, which
  key, what tolerance. This is what turns a step list into a tree, and it comes
  from an argument in a room, not from a form.

## What lands where

```
degustia modo=processo, one per respondent
        └─► clients/<client>/discovery/<respondente>.processo.json
                ├─► clients/<client>/README.md   (fieldbook §1-§6)
                ├─► discovery/DIVERGENCIAS.md    (when 2+ respondents)
                └─► discovery/decision-tree.yaml (the auditable decision)
                        └─► automation/<engine>/  (condition/transform steps)
```

Gates, all convention-by-presence (no folder → no change):

| Gate | Refuses |
|---|---|
| `./scripts/check-client-artifacts.sh --discovery` | malformed `processo.json`, duplicate respondent key, 2+ respondents with no `DIVERGENCIAS.md` |
| `./scripts/check-client-artifacts.sh --decision-tree` | a branch with no `origem`, a branch pointing at a step that does not exist |

Both are in `make validate`. The schema is fetched from the degustia MCP
(`report_schema`) and never vendored — a copied contract drifts in silence.
Degustia absent is a loud SKIP, because this repo must work without it.

## When NOT to use any of this

A single obvious automation with a caller who already knows what they want
("when a deal is qualified, notify #sales") needs `client-intake.md` and
nothing on this page. Multi-respondent discovery is for a process nobody has
mapped, where the proposal itself is the deliverable — and where getting the
account wrong is what makes the build wrong later.
