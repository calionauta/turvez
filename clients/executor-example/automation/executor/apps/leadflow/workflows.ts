import { workflow, object, number, string, NonRetryableError } from "apps";
import { forwardLead } from "./tools.ts";

// The durable side. `step.do` gives each step its own checkpoint and retry
// policy. `ctx.sql` is deliberately ABSENT in a workflow body: reads and writes
// go through `step.runQuery` / `step.runMutation` so each one is replayable.
export const enrichLead = workflow(
  {
    description: "Enrich one lead in the CRM, then record the verdict",
    input: object({ leadId: number() }),
    output: object({ verdict: string(), crmId: string() }),
  },
  async (ctx, input) => {
    // A mutation reached through a step: the write is a checkpoint too.
    const forwarded = await ctx.step.runMutation("mark-forwarded", forwardLead, {
      leadId: input.leadId,
    });

    const enriched = await ctx.step.do(
      "enrich",
      {
        retries: { limit: 3, delay: "5 seconds", backoff: "exponential" },
        timeout: "20 seconds",
      },
      async (stepCtx) => {
        const response = await stepCtx.fetch("https://api.example-crm.test/enrich", {
          method: "POST",
          headers: { "content-type": "application/json" },
          body: JSON.stringify({ leadId: input.leadId }),
        });
        // 4xx is our bug, not a transient fault: retrying burns the budget and
        // turns a clear failure into a slow one.
        if (response.status >= 400 && response.status < 500) {
          throw new NonRetryableError(`enrich rejected: ${response.status}`);
        }
        if (!response.ok) throw new Error(`enrich failed: ${response.status}`);
        return (await response.json()) as { crmId: string };
      },
    );

    return { verdict: forwarded.verdict, crmId: enriched.crmId };
  },
);
