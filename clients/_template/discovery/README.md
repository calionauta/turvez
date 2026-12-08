# Discovery — TODO-CLIENT

Convention by presence: this folder exists only in a client that ran a
discovery interview. No folder, nothing to validate, nothing changes.

Copy `clients/_template/discovery/` when opening a client that needs one.

## What goes here

| File | What it is | Produced by |
|---|---|---|
| `<respondente>.processo.json` | one per person interviewed | degustia `modo=processo` |
| `DIVERGENCIAS.md` | where the accounts differ | us, after reading them all |
| `decision-tree.yaml` | the decision the automation implements | us, from the interviews |

`<respondente>` is the person or the role — `ana-atendimento`, `beto-ti`. It is
the key: two files with the same key is an error, not an overwrite.

## Why more than one file

Different roles describe the same process differently, and that is the whole
point of interviewing four of them:

- people who do the work describe the real path, including the parts they fixed
  themselves;
- IT describes what is integrable, which is a different (and smaller) set;
- governance describes what must not happen, which no operator will volunteer.

Interview them **separately and in parallel** when you can: a shared session
anchors everyone on the first account given, and the second person then
qualifies instead of contradicting. When you cannot, run the operational
interview first and write it down before talking to leadership.

`DIVERGENCIAS.md` is required as soon as there is more than one respondent.
Report both accounts; do not average them into one. A finding of the form "the
status comes from two systems, not one" is the deliverable.

## The gate

```bash
./scripts/check-client-artifacts.sh      # validates against degustia's schema
TURVEZ_DISCOVERY_STRICT=1 ./scripts/...   # CI: degustia absent becomes a failure
```

The schema is asked from the degustia MCP (`report_schema`, tool
`degustia-schema.py`) — never copied into this repo. If degustia is not
installed the gate prints a loud SKIP and passes, because this repo must work
without it.

## Before you write a decision tree

Every branch needs `origem`: `processo.json#<caminho>`, `entrevista:<quem>`,
`workshop:<data>`, `sistema:<nome>`, or the explicit word `hipotese`. A branch
you cannot source is a branch you invented, and the client will approve it
assuming someone checked. `    ./scripts/check-client-artifacts.sh --decision-tree` refuses it.
