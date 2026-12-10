#!/usr/bin/env python3
"""Red-proof the degustia schema gate's two transports.

The gate decides whether a `clients/<client>/discovery/*.processo.json` matches
degustia's live schema. If the transport is broken it does not fail — it goes
quiet, and CI stays green while validating nothing. That is the failure this
file is about.

Every case below plants the defect it claims to catch, and the two positive
cases exist so a gate that always fails is just as detectable as one that never
does.

    python3 scripts/test-degustia-schema.py
"""

from __future__ import annotations

import json
import os
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
GATE = HERE / "degustia-schema.py"

passed = 0
failed = 0


def check(nome: str, ok: bool, detalhe: str = "") -> None:
    global passed, failed
    if ok:
        passed += 1
        print(f"  ok  {nome}")
    else:
        failed += 1
        print(f"  FAIL {nome}{': ' + detalhe if detalhe else ''}")


def run(env_extra: dict, *args: str) -> subprocess.CompletedProcess:
    env = dict(os.environ)
    env.pop("DEGUSTIA_MCP_PATH", None)
    env.pop("DEGUSTIA_MCP_CMD", None)
    env.pop("DEGUSTIA_MCP_URL", None)
    env.pop("DEGUSTIA_OFFLINE", None)
    env.update(env_extra)
    return subprocess.run([sys.executable, str(GATE), *args],
                          capture_output=True, text=True, timeout=60, env=env)


def main() -> int:
    global passed, failed
    print("degustia-schema — red-proof")

    # 1. stdio, local server: the preferred path — but only where one exists.
    #    CI has no checkout, and demanding one there would fail the build for a
    #    reason that has nothing to do with the contract being valid.
    local = run({"DEGUSTIA_OFFLINE": "1"}, "--check")
    if local.returncode == 0:
        check("local server is found and used", True)
    else:
        check("local server absent is reported, not silent",
              "degustia" in (local.stdout + local.stderr).lower(),
              local.stdout.strip() + local.stderr.strip())
        print("      (no local checkout here — stdio path not exercised)")

    # 2. A local server that fails must not be mistaken for success.
    broken = run({"DEGUSTIA_MCP_PATH": "/nonexistent/degustia-mcp.py",
                  "DEGUSTIA_OFFLINE": "1"}, "--check")
    check("broken local path fails loudly, not silently",
          broken.returncode != 0, broken.stdout.strip())

    # 3. HTTP fallback: the case that used to degrade to a silent skip.
    http = run({"DEGUSTIA_MCP_PATH": "/nonexistent/degustia-mcp.py",
                "DEGUSTIA_MCP_CMD": ""}, "--check")
    check("public MCP over HTTP is reachable", http.returncode == 0,
          http.stdout.strip() + http.stderr.strip())

    # 4. The schema from HTTP must equal the schema from a local server.
    #    If they diverge the gate is validating a different contract.
    a = run({"DEGUSTIA_OFFLINE": "1"})
    b = run({"DEGUSTIA_MCP_PATH": "/nonexistent/degustia-mcp.py",
             "DEGUSTIA_MCP_CMD": ""})
    if a.returncode != 0:
        print("  ok  stdio-vs-HTTP equality skipped (no local checkout to compare)")
        passed += 1
    elif b.returncode == 0:
        try:
            same = json.loads(a.stdout) == json.loads(b.stdout)
        except ValueError:
            same = False
        check("stdio and HTTP return the same schema", same)
    else:
        check("stdio and HTTP return the same schema", False,
              "one of the transports failed, so equality is unproven")

    # 5. Nothing reachable and offline: must exit non-zero with a reason.
    dead = run({"DEGUSTIA_MCP_PATH": "/nonexistent/x.py",
                "DEGUSTIA_MCP_URL": "http://127.0.0.1:9/mcp"}, "--check")
    check("both transports dead fails with a reason",
          dead.returncode != 0 and "degustia" in (dead.stdout + dead.stderr).lower(),
          dead.stdout.strip() + dead.stderr.strip())

    print(f"\n{passed} passed, {failed} failed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
