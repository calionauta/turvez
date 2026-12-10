import { appCron, defineApp, router } from "apps";
import { requirements } from "./requirements.ts";
import { listLeads, forwardLead, refund, ping, syncLeads } from "./tools.ts";
import { crmLead } from "./webhooks.ts";
import { enrichLead } from "./workflows.ts";

// The entry point. The default export is what the runtime compiles and deploys,
// and the filename must be index.ts — `app.ts` deploys as a file nobody imports.
//
// `appCron` points at a MUTATION (not a workflow), and that mutation must be
// mounted in the static `tools` router below, not in a dynamic one.
export default defineApp(requirements, {
  tools: router({ listLeads, forwardLead, refund, ping, syncLeads }),
  workflows: { enrichLead },
  webhooks: { crmLead },
  schedules: {
    nightlySync: appCron({ expression: "0 2 * * *", timezone: "America/Sao_Paulo" }, syncLeads, {
      limit: 25,
    }),
  },
});
