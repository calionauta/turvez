---
name: leadflow
description: Route leads from the CRM webhook into the CRM, enrich them durably, and refund within the approval threshold. Use when asked what happened to a lead, to push a stored lead forward, or to refund one.
---

# leadflow

Three surfaces, one app. Read this before calling any tool.

## What this app owns

- `leads` table — every accepted webhook delivery, keyed by the provider's event
  id so a redelivery is a no-op (`provider_id` is UNIQUE).
- The CRM and billing accounts — declared in `requirements.ts` as **app** scope,
  so unattended runs have a credential.

## Tools, and when to reach for which

| Tool | When |
|---|---|
| `listLeads` | First. Never guess a lead id; read the list. |
| `forwardLead` | The lead exists and is not yet in the CRM. Idempotent per lead. |
| `refund` | Money moves. Above the threshold this parks until a human approves — do not retry, wait. |
| `syncLeads` | Normally a 02:00 schedule. Call it only to catch up deliberately. |

## Things that will bite you

- A refund over the threshold returns as *waiting for approval*, not as an error.
  Retrying creates a second request. Ask the operator instead.
- `enrichLead` is a workflow: it retries 3× with exponential backoff. A 4xx is
  terminal (`NonRetryableError`) and will **not** retry — that is a bug to fix,
  not a transient failure to retry.
- Verdicts: `vip` ≥ R$500, `standard` below, `unroutable` for a malformed
  address. Threshold lives in `domain/lead.ts` and the schedule target must
  never carry an `approval` hook (the engine rejects it).
