#!/usr/bin/env python3
"""degustia-schema.py — serves the processo.json schema, or nothing at all.

The discovery artifacts in `clients/<client>/discovery/` are produced by
degustia's `modo=processo`. Their contract is degustia's Pydantic model, and
this repo must not copy it: a vendored schema drifts in silence, and the whole
point of validating is to notice drift.

So the schema is *asked for*, from the one place that owns it — the `degustia`
MCP tool `report_schema`. Two subcommands keep that honest:

    degustia-schema.py --check     exit 0 if the schema is reachable, 1 if not
    degustia-schema.py             print the schema as JSON on stdout

Why an MCP round trip and not `import schemas.processo`: the gate must work in
a checkout that does not have the degustia repo cloned next to it. The MCP is
stdio and local (`plugin/mcp.json`), so the only thing required is the command
in `DEGUSTIA_MCP_CMD` (default: find `degustia-mcp.py` via
`DEGUSTIA_MCP_PATH`, else give up and let the gate say so).

Absence is never fatal: see check-discovery.py. A repo without degustia is a
fully supported way to run turvez.
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys

PROTOCOL = "2025-11-25"
TIMEOUT_S = 30


def _candidatos():
    """Onde procurar o servidor MCP do degustia, em ordem de preferência."""
    env = os.environ.get("DEGUSTIA_MCP_CMD")
    if env:
        return [env.split()]
    caminho = os.environ.get("DEGUSTIA_MCP_PATH")
    if caminho:
        return [[sys.executable, caminho]]
    # Convenções locais, sem adivinhação: um username explícito e o cwd.
    palpites = [
        os.path.expanduser("~/Development/degustia/plugin/degustia-mcp.py"),
        os.path.expanduser("~/degustia/plugin/degustia-mcp.py"),
        os.path.join(os.getcwd(), "degustia/plugin/degustia-mcp.py"),
        os.path.join(os.path.dirname(os.getcwd()), "degustia/plugin/degustia-mcp.py"),
    ]
    return [[sys.executable, p] for p in palpites if os.path.isfile(p)]


def _falar(cmd: list[str]) -> dict:
    """Uma rodada de JSON-RPC: initialize + tools/call report_schema."""
    pedidos = [
        {"jsonrpc": "2.0", "id": 1, "method": "initialize",
         "params": {"protocolVersion": PROTOCOL, "capabilities": {},
                    "clientInfo": {"name": "turvez-discovery-gate", "version": "1"}}},
        {"jsonrpc": "2.0", "id": 2, "method": "tools/call",
         "params": {"name": "report_schema", "arguments": {"type": "processo"}}},
    ]
    entrada = "\n".join(json.dumps(p) for p in pedidos) + "\n"
    proc = subprocess.run(cmd, input=entrada, capture_output=True, text=True,
                          timeout=TIMEOUT_S, env=dict(os.environ, DEGUSTIA_MCP_ANON="1"))
    for linha in (proc.stdout or "").splitlines():
        linha = linha.strip()
        if not linha:
            continue
        try:
            msg = json.loads(linha)
        except ValueError:
            continue
        if msg.get("id") != 2:
            continue
        if "error" in msg:
            raise RuntimeError(f"report_schema falhou: {msg['error']}")
        conteudo = (msg.get("result") or {}).get("content") or []
        if not conteudo:
            raise RuntimeError("report_schema devolveu resposta vazia")
        texto = conteudo[0].get("text") or ""
        try:
            return json.loads(texto)
        except ValueError:
            # O MCP pode devolver JSON já embrulhado em markdown.
            inicio, fim = texto.find("{"), texto.rfind("}")
            if inicio >= 0:
                return json.loads(texto[inicio:fim + 1])
            raise RuntimeError("report_schema não devolveu JSON") from None
    raise RuntimeError(f"sem resposta do MCP (exit {proc.returncode}): "
                       f"{(proc.stderr or '').strip()[:200]}")


def obter() -> dict:
    """Schema do processo, ou RuntimeError explicando por que não deu."""
    comandos = _candidatos()
    if not comandos:
        raise RuntimeError(
            "servidor MCP do degustia não encontrado — aponte DEGUSTIA_MCP_PATH "
            "para o degustia-mcp.py, ou DEGUSTIA_MCP_CMD para o comando completo"
        )
    ultimo = None
    for cmd in comandos:
        if not shutil.which(cmd[0]) and not os.path.isfile(cmd[0]):
            continue
        try:
            return _falar(cmd)
        except Exception as exc:  # noqa: BLE001 - tenta o próximo candidato
            ultimo = exc
    raise RuntimeError(str(ultimo) if ultimo else "nenhum candidato executável")


def main(argv: list[str]) -> int:
    check = "--check" in argv
    try:
        esquema = obter()
    except Exception as exc:  # noqa: BLE001 - a ausência é sempre reportada, nunca fatal aqui
        if check:
            print(f"degustia-schema: indisponível ({exc})", file=sys.stderr)
            return 1
        print(f"degustia-schema: {exc}", file=sys.stderr)
        return 2
    if check:
        print("degustia-schema: disponível")
        return 0
    json.dump(esquema, sys.stdout, ensure_ascii=False, indent=2)
    sys.stdout.write("\n")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
