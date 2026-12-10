import { defineProvider, secrets, object, string } from "apps";

// Where a provider is declared: its auth method and the hosts its credential may
// be sent to. `hosts` is not decoration — declaring a `request` without it is a
// runtime error, and with it a bug in tool code cannot send the token elsewhere.
export const crm = defineProvider({
  name: "Example CRM",
  hosts: ["api.example-crm.test"],
  auth: {
    token: secrets({
      label: "API token",
      fields: object({ token: string() }),
    }),
  },
});

export const billing = defineProvider({
  name: "Example Billing",
  hosts: ["api.example-billing.test"],
  auth: {
    token: secrets({
      label: "API token",
      fields: object({ token: string() }),
    }),
  },
});
