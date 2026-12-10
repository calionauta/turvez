import { object, type Webhook } from "apps";
import type { WebhookContext } from "apps";
import { toLead } from "./domain/lead.ts";
import { requirements } from "./requirements.ts";

const Empty = object({});

// Manual setup (`setup`, not `register`): this provider has no API to create a
// webhook, so the operator copies the Callback URL and signing secret into the
// provider UI. That is the common case, and the one worth copying.
//
// Limits that shape the handler: 45 seconds, 1 MiB body, and NO automatic
// deduplication or replay. So verify first, store idempotently, and return fast.
export const crmLead = {
  account: { app: "crm" },
  config: Empty,
  state: Empty,
  setup: {
    instructions:
      "In the CRM, add a webhook pointing at the Callback URL, using the signing secret shown here.",
    signingSecret: "executor",
  },
  async handle(ctx, { request, secret }) {
    const bytes = await request.arrayBuffer();

    const signature = request.headers.get("x-example-signature");
    if (signature === null || !/^sha256=[a-f0-9]{64}$/.test(signature)) {
      return new Response("invalid signature", { status: 401 });
    }
    const key = await crypto.subtle.importKey(
      "raw",
      new TextEncoder().encode(secret),
      { name: "HMAC", hash: "SHA-256" },
      false,
      ["verify"],
    );
    const digest = Uint8Array.from(
      signature.slice(7).match(/../g) ?? [],
      (pair) => Number.parseInt(pair, 16),
    );
    if (!(await crypto.subtle.verify("HMAC", key, digest, bytes))) {
      return new Response("invalid signature", { status: 401 });
    }

    const lead = toLead(JSON.parse(new TextDecoder().decode(bytes)));
    if (lead === null) return new Response("bad payload", { status: 400 });

    // `provider_id` is UNIQUE in 0001_leads.sql, so a redelivery is a no-op
    // rather than a duplicate lead — the idempotency the engine does NOT give us.
    ctx.sql.exec(
      "INSERT OR IGNORE INTO leads (provider_id, email, amount_cents) VALUES (?, ?, ?)",
      lead.providerId,
      lead.email,
      lead.amountCents,
    );

    // Anything slow belongs in a workflow: the caller is holding this response
    // open, and 45 seconds is not where a retry loop lives.
    return new Response("ok", { status: 200 });
  },
} satisfies Webhook<
  WebhookContext<typeof requirements, "app">,
  Record<string, never>,
  Record<string, never>
>;
