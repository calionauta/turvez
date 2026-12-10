import { object, query, string } from "apps";
import type { QueryContext } from "apps";
import type { requirements } from "./requirements";

// The equivalent of the old `personal.ping` recipe: echo the input back, with a
// `pong`. Kept trivial on purpose — it is the "is the host wired up?" check.
export const ping = query(
  {
    description: "Smoke check: returns pong plus the input it received",
    input: object({ echo: string() }),
    output: object({ pong: boolean(), echo: string() }),
  },
  async (_ctx: QueryContext<typeof requirements>, { echo }) => ({ pong: true, echo }),
);
