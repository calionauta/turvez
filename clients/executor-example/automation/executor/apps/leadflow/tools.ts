import { mutation, query, object, number, string, type QueryContext, type MutationContext } from "apps";
import { classify, needsApproval } from "./domain/lead.ts";
import { requirements } from "./requirements.ts";

export type QueryCtx = QueryContext<typeof requirements>;
export type MutationCtx = MutationContext<typeof requirements>;

export const listLeads = query(
  {
    description: "List recently received leads with their routing verdict",
    input: object({ limit: number() }),
    output: object({ leads: string() }),
  },
  async (ctx: QueryCtx, { limit }) => ({
    // `ctx.sql` is the app's own SQLite. Reads go through a query and writes
    // through a mutation, so the runtime can tell an agent's read from its write.
    leads: JSON.stringify(
      ctx.sql.exec("SELECT id, email, verdict FROM leads ORDER BY id DESC LIMIT ?", limit).toArray(),
    ),
  }),
);

export const forwardLead = mutation(
  {
    description: "Push a stored lead into the CRM",
    input: object({ leadId: number() }),
    output: object({ forwarded: boolean(), verdict: string() }),
  },
  async (ctx: MutationCtx, { leadId }) => {
    const row = ctx.sql
      .exec("SELECT email, amount_cents FROM leads WHERE id = ?", leadId)
      .toArray()[0] as { email: string; amount_cents: number | null } | undefined;
    if (row === undefined) throw new Error(`no lead ${leadId}`);

    const verdict = classify({
      providerId: String(leadId),
      email: row.email,
      amountCents: row.amount_cents,
    });
    if (verdict === "unroutable") return { forwarded: false, verdict };

    // Durability inside a tool is not a thing: if this call matters enough to
    // retry, it belongs in a workflow (`ctx.step.do`), not here.
    const response = await ctx.fetch("https://api.example-crm.test/leads", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ email: row.email }),
    });
    if (!response.ok) throw new Error(`CRM ${response.status}`);

    ctx.sql.exec("UPDATE leads SET verdict = ? WHERE id = ?", verdict, leadId);
    return { forwarded: true, verdict };
  },
);

// The schedule target: app-wide, so NO approval hook (the runtime rejects an app
// schedule pointing at a mutation that carries one) and typed for "app".
export const syncLeads = mutation(
  {
    description: "Re-route leads that never got a verdict",
    input: object({ limit: number() }),
    output: object({ synced: number() }),
  },
  async (ctx: MutationCtx, { limit }) => {
    const rows = ctx.sql
      .exec("SELECT id FROM leads WHERE verdict = 'new' ORDER BY id LIMIT ?", limit)
      .toArray() as { id: number }[];
    for (const { id } of rows) {
      ctx.sql.exec("UPDATE leads SET verdict = 'standard' WHERE id = ?", id);
    }
    return { synced: rows.length };
  },
);

// Refunds: the approval rule sees the input, so a threshold is a rule in the
// tool, not a second workflow. The runtime enforces it BEFORE the body runs.
export const refund = mutation(
  {
    description: "Refund a lead. Over the threshold, a human must approve first",
    input: object({ leadId: number(), amountCents: number() }),
    approval: (input: { amountCents: number }) =>
      needsApproval(input.amountCents) ? "user-approval" : "approved",
    output: object({ refunded: boolean() }),
  },
  async (ctx: MutationCtx, { leadId }) => {
    const response = await ctx.fetch("https://api.example-billing.test/refunds", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ lead: leadId }),
    });
    if (!response.ok) throw new Error(`billing ${response.status}`);
    return { refunded: true };
  },
);

export const ping = query(
  {
    description: "Smoke check",
    input: object({ message: string() }),
    output: object({ ok: boolean(), message: string() }),
  },
  async (_ctx: QueryCtx, { message }) => ({ ok: true, message }),
);
