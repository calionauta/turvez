import { defineApp, router } from "apps";
import { requirements } from "./requirements";
import { ping } from "./tools";

// The personal client's smoke test, on the default engine. One app, one deploy:
// it exists so `personal` exercises the same path a real client does.
export default defineApp(requirements, {
  tools: router({ ping }),
});
