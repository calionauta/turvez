// Pure business rules. Nothing here imports `apps`, and `check-executor.sh`
// fails the build if it ever does — so this file survives an engine change
// unchanged, which is the whole point of keeping it separate.
//
// It is also the only part of the app testable with plain `node --test`.

export type Lead = {
  readonly providerId: string;
  readonly email: string;
  readonly amountCents: number | null;
};

export type Verdict = "vip" | "standard" | "unroutable";

/** The split from the dagnats `invoice-paid-route` recipe, kept as the reference. */
export function classify(lead: Lead, vipThresholdCents = 500_00): Verdict {
  if (!looksLikeEmail(lead.email)) return "unroutable";
  if (lead.amountCents === null) return "standard";
  return lead.amountCents >= vipThresholdCents ? "vip" : "standard";
}

/** Refunds above this need a human. The number lives here so a test can hold it. */
export const REFUND_APPROVAL_THRESHOLD_CENTS = 10_000;

export function needsApproval(amountCents: number): boolean {
  return amountCents > REFUND_APPROVAL_THRESHOLD_CENTS;
}

export function looksLikeEmail(value: string): boolean {
  return /^[^@\s]+@[^@\s.]+\.[^@\s]+$/.test(value);
}

/**
 * Provider payload -> our shape.
 *
 * Written before the POST is accepted, so a malformed body is rejected inside
 * the 45-second webhook budget instead of failing later inside a run where the
 * failure is harder to attribute.
 */
export function toLead(body: unknown): Lead | null {
  if (typeof body !== "object" || body === null) return null;
  const raw = body as Record<string, unknown>;
  const id = raw.id;
  const email = raw.email;
  if (typeof id !== "string" || id === "") return null;
  if (typeof email !== "string") return null;
  const amount = raw.amount_cents;
  return {
    providerId: id,
    email,
    amountCents: typeof amount === "number" && Number.isFinite(amount) ? amount : null,
  };
}
