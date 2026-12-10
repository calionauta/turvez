# distribution — how turvez and degustia reach someone

Two skills, one MCP server, three audiences. This page is the map: what exists,
who installs what, and how a question gets routed to the right piece. It stays
short on purpose; the detail lives in the skill files.

## What exists

```
turvez                    skill + Go CLI        PUBLIC repo
  └ answers "where does this run" and "build it"
  └ has NO MCP (the `turvez` binary is a read-only router)

degustia              thin skill            publishable, NO catalog
  └ answers "what should I ask the client"
  └ conducts the interview; the judgement comes from the MCP

degustia (MCP)            remote server         catalog NEVER leaves the repo
  └ recommend | entrevista | processo_mapa | render_report | ...
  └ also serves its own skill via guide() and as an MCP resource
```

The catalog, the ranking rules and the 32 deterministic questions live in the
**private** repo. What is public is the thin skill and the MCP URL. That is the
boundary — everything below follows from it.

## Who installs what

| Who | Needs | One line |
|---|---|---|
| **Commercial partner** (diagnosis for a client) | the MCP only | `pi mcp add degustia --url https://degustia-mcp.calionauta.com/mcp` |
| ...same, on another host | the MCP only | `opencode mcp add degustia --url <URL> --global` · `codex mcp add degustia --url <URL>` · `claude mcp add --transport http degustia <URL>` |
| **Partner without an MCP-capable host** | the thin skill | `npx skills add calionauta/degustia -g` |
| **turvez operator** (you) | turvez skill + clone | `npx skills add calionauta/turvez -g` |

> **Never** install from the private monorepo's OLD name. `calionauta` once had a
> repo called `sommelier-ia`; it was renamed to `degustia-full`, and GitHub still
> redirects the old name. So `npx skills add calionauta/sommelier-ia` names the
> PRIVATE repo, finds **4** skills there and installs all of them.
>
> **Who this actually reaches, measured 2026-12-08:** a machine with a working
> credential (a GitHub session, `gh` auth, or the macOS keychain helper) clones it
> and installs the engine plus the catalog-maintenance skills. A partner without
> access fails at `could not read Username for 'https://github.com'` — the repo
> being private is what stops them, not the name.
>
> So this is not an open leak; it is a **wrong-command trap**. It silently
> installs the wrong 4 skills on any machine that already has credentials —
> including yours — and it tells a partner nothing about why it failed.
> The only correct install line is the PUBLIC repo: `calionauta/degustia`.

A partner does **not** need a skill installed: the MCP hands over the interview
script through `guide()` and as the resource
`skill://degustia/SKILL.md`. Fewer moving parts, less drift.

Cloning is only needed for the *build* half. Reaching the repo is a consequence
of deciding to build, never a prerequisite — the skill asks first.

## How a question reaches the right piece

The only signal a host reads before loading anything is a skill's
`description`. Each one therefore has to own a distinct trigger phrase:

```
"diagnose our AI use"            -> degustia (skill) + MCP
"what should I ask this client"  -> turvez -> references/proposal-questions.md
"automate this"                  -> turvez (skill) -> picks the engine
```

`proposal-questions.md` does **not** fire on its own: it is a reference reached
from inside the turvez skill. A partner who needs those questions without turvez
needs them as their own skill — that is a deliberate open decision, not an
oversight.

## The two moments

```
1. BEFORE SELLING                        2. BEFORE BUILDING
   proposal-questions.md                    degustia modo=processo
   9 questions to IT/legal/leadership       32 questions to the operator
        |                                        |
   a blocking one open = stop                yields processo.json
        |                                        |
   answers in perguntas.yaml                seeds the fieldbook
```

These are **different interviews**. The first asks what the organisation will
allow; the second asks what the person actually does. Asking both of the same
operator produces confident answers about the wrong half.

## Traps

- **Skill without the MCP** degrades quietly: the host improvises catalog and
  prices. With no MCP, say the recommendation is indicative — never present it
  as curation.
- **Skill and MCP must ship together.** A new skill against an old MCP tells the
  host to call a tool that is not there.
- **One degustia repo.** `calionauta/degustia` is public and holds everything:
  the prose skill a partner installs, the engine, and the catalog with prices
  and caveats. The catalog was never the moat; staying current with it is.
  What a partner installs is still the thin skill
  (`npx skills add calionauta/degustia`); a diagnosis can also run fully offline
  from a clone.
- **`calionauta/degustia-full` is archived — do not point anyone at it.** It was
  the private monorepo, and the public repo used to be a build output of
  `public-mirror/` inside it, published with `git subtree push`. That split is
  gone: the engine is in the open repo now, and the mirror script with it. If a
  page still tells you to publish with `git subtree push`, it is describing the
  old shape.
- **The public skill is `degustia`, the engine is `degustia-diagnostico`.**
  Two skills answering to one trigger is how a host loads the wrong one.
- **`opencode mcp add` writes the project config by default.** Without
  `--global` the server exists only in that directory. Verified by running it.
