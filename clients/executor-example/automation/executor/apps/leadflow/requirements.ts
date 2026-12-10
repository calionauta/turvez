import { crm, billing } from "./providers.ts";

// `app` = one account shared by the whole app. This is what an unattended caller
// needs: a cron schedule or a webhook has nobody behind it, so a `user` account
// would simply be absent when the job runs.
//
// That distinction fails quietly — the run starts, the account is missing, and
// the tool errors at call time. It is the first thing people get wrong.
export const requirements = { app: { accounts: { crm, billing } } };
