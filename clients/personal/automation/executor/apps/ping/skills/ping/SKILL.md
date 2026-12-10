---
name: personal-ping
description: Check that this Executor host is reachable and its tools run.
---

1. Call `ping` with any string.
2. Expect `{ pong: true, echo: <what you sent> }`.

If it fails, the host is down or the app is not deployed — say that plainly
instead of retrying.
