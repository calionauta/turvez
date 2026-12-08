# Proposal questions: what to ask before writing one, and who answers

Load this **before writing a proposal** — not before building. Building has
`client-intake.md` (2 questions) and `discovery.md` (the degustia interview).
This page is the layer above both: the decisions that are not about the process
being automated, but about whether the engagement can happen at all.

## Why this is a file and not a prompt

An agent asked "generate the questions for this client" produces a different
list each time, forgets the one that mattered, and invents targets nobody
measured. The questionnaire for operators already lives in code for exactly
this reason (`degustia/scripts/entrevista.py`, 32 deterministic questions).
These live here for the same reason: the list is fixed, the answers are
per-client, and the gap is visible instead of remembered.

## Who answers what

The degustia interview is written in the first person of the person who owns
the pain ("what task do *you* do"). IT, legal and governance are not that
person, which is why `discovery.md` says the instrument would collect confident
answers to the wrong questions. Those three audiences get the questions below.

| Audience | Instrument | Where the answers land |
|---|---|---|
| Operators (2-3) | degustia `modo=processo` | `<respondente>.processo.json` |
| **IT** | questions T1–T4 below | `perguntas.yaml` |
| **Legal / governance** | questions G1–G3 below | `perguntas.yaml` |
| **Leadership** | questions L1–L2 below | `perguntas.yaml` |

## Blocking vs premise

Each question carries a class, and the two are not the same kind of thing:

- **bloqueante** — the proposal cannot be written without the answer, because
  the answer changes the **shape** of what is being sold (who builds, where it
  runs, how long it takes). Spelling it out as an assumption would be inventing
  a fact.
- **premissa** — the proposal can be written, stating the assumption, and the
  client corrects it during the first conversation. Writing it down is what
  makes it correctable.

`./scripts/check-client-artifacts.sh --perguntas` refuses a client with a
proposal that still has a **bloqueante** open. Premissas are allowed to stay
open — that is what the word means.

## The wording you actually say

The text in Portuguese is the wording verbatim — do not paraphrase it live. An
interviewer improvising the question is how two clients get asked two different
things and the answers stop being comparable. The English above is for whoever
reads this repo; the block below is what leaves the room.

```
T1  Em que plataforma a URA (Unidade de Resposta Audível — o menu automático do
    telefone) roda hoje, e o fornecedor guarda a conversa entre uma mensagem e a
    seguinte?
T2  Tem alguém de TI disponível nas semanas do piloto para liberar acesso a APIs
    (Application Programming Interface — a interface programável dos sistemas
    internos) e credenciais?
T3  Quais sistemas têm API, com qual credencial, e quem é o dono de cada uma?
T4  Quem é o dono legal dos dados dos participantes, e onde esses dados podem
    ficar?
G1  Existe restrição jurídica da Fundação a software sob AGPL (Affero General
    Public License — licença que obriga a publicar o código de quem oferece o
    software como serviço) ou a recursos que só existem na versão paga?
G2  O que nunca pode acontecer sem uma pessoa decidindo antes?
G3  Quem aprova o texto de cada resposta automática, e em quanto tempo a
    aprovação costuma sair?
L1  Qual número o atendimento mede hoje, e qual seria considerado "melhorou"?
L2  Qual é o teto de orçamento do ano, e quem assina?
```

## IT

**T1 — blocking.** On what platform does the voice response system (URA, Unidade
de Resposta Audível — the automated phone menu) run today, and does the provider
hold the conversation between one message and the next?

*Why:* the provider that already holds the thread of a conversation is work
already paid for. If they hold it, the pilot is an integration; if they do not,
that layer has to be built and it becomes the longest item in the schedule.
*Answer shape:* provider name + `sim`/`nao`/`nao sei` for the thread.

**T2 — blocking.** Is there someone in IT available during the pilot weeks to
grant access to APIs (Application Programming Interface — the programmable
interface of internal systems) and credentials?

*Why:* no integration moves without this person, regardless of who builds it.
With them, building internally is even possible.
*Answer shape:* `sim`/`nao` + hours per week.

**T3 — premise.** Which systems have an API, with which credential, and who owns
each one?

*Why:* this is what turns the decision tree into real steps. It is per-system,
so it can be filled in as the pilot narrows scope.
*Answer shape:* one row per system: name, has API, credential owner.

**T4 — premise.** Who is the legal owner of participant data, and where may that
data physically reside?

*Why:* decides whether the pilot can run on the consultancy's server or must
stay inside the client's infrastructure.
*Answer shape:* `dentro`/`fora`/`sob contrato` + who signs.

## Legal / governance

**G1 — blocking.** Does the client have a legal restriction on software under
AGPL (Affero General Public License — a licence that obliges whoever offers the
software as a service to publish its source) or on features that exist only in a
paid edition?

*Why:* it decides which automation engine may be used, and the licence cost is a
contract term, not a technical preference.
*Answer shape:* `sim`/`nao`/`nao sei` + whether it was already reviewed.

**G2 — premise.** What must never happen without a human deciding first?

*Why:* this is the limit that shapes every automated branch. The degustia
interview already asks it of the person who owns the pain
(`governanca_limite`); governance has a different answer and both are needed.
*Answer shape:* a list, one per line.

**G3 — premise.** Who approves the wording of each automated answer, and how long
does that approval usually take?

*Why:* approval is a step in every cycle. If it takes two weeks, a weekly cycle
does not exist and the schedule has to say so before it starts.
*Answer shape:* role + days.

## Leadership

**L1 — blocking.** What number does the current service measure, and what would
count as "it got better"?

*Why:* it is the baseline. Without it the pilot's result has nothing to compare
against and proves nothing.
*Answer shape:* the metric, its value today, and the target — or `nao medimos`.

**L2 — premise.** What is the budget ceiling for the year, and who signs?

*Why:* it bounds the scope that can be proposed, and naming it early avoids a
proposal that is technically right and commercially dead.
*Answer shape:* value or `a definir` + role.

## What this does NOT ask

No question here decides the engine, the model, or the architecture. Those are
answers **derived** from T1/T4/G1, recorded in `client.yaml`
(`docs/client-spine.md#choosing-the-engine`). A proposal that asks the client to
choose an engine has moved a decision it cannot make.

Nothing here asks for a number the client does not already measure. Inventing a
target for someone else's business is how a pilot fails against a bar nobody
agreed to.
