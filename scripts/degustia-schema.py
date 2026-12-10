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
a checkout that does not have the degustia repo cloned next to it. Two
transports, tried in this order:

1. **stdio** — a local `degustia-mcp.py`, found via `DEGUSTIA_MCP_CMD` or
   `DEGUSTIA_MCP_PATH` (or the usual checkouts). Exact same version as the
   operator's clone, so it is preferred when present.
2. **HTTP** — the public endpoint in `DEGUSTIA_MCP_URL` (default
   `https://degustia-mcp.calionauta.com/mcp`). `report_schema` is in the
   server's anonymous allowlist, so this needs no credential. This is what lets
   CI run the contract with no checkout at all, which is the case that used to
   degrade to a silent skip.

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
DEFAULT_HTTP_URL = "https://degustia-mcp.calionauta.com/mcp"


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


def _pausa(segundos: float) -> None:
    import time
    time.sleep(segundos)


def _falar_http(url: str) -> dict:
    """A mesma rodada JSON-RPC, sobre Streamable HTTP.

    Só `urllib` da stdlib: este script roda em checkouts que não têm nada
    instalado, e uma dependência extra aqui derrubaria o gate por motivo errado.
    """
    import urllib.error
    import urllib.request

    def rpc(payload: dict, session: str | None = None):
        corpo = json.dumps(payload).encode()

        def uma_vez():
            req = urllib.request.Request(url, data=corpo, method="POST")
            req.add_header("Content-Type", "application/json")
            req.add_header("Accept", "application/json, text/event-stream")
            # The default `Python-urllib/x.y` UA is refused with 403 by the edge
            # in front of the MCP (verified: 403 with it, 200 without). Naming
            # ourselves is honest and is what makes this transport work at all.
            req.add_header("User-Agent", "turvez-discovery-gate/1")
            if session:
                req.add_header("mcp-session-id", session)
            with urllib.request.urlopen(req, timeout=TIMEOUT_S) as resp:
                return resp.headers.get("mcp-session-id"), resp.read().decode()

        # The MCP itself never answers 409 (no such code path in the server):
        # it comes from the edge when several CI jobs open sessions at once.
        # A transient conflict must not fail a build that validated nothing,
        # and it must not be retried forever either.
        for tentativa in range(3):
            try:
                return uma_vez()
            except urllib.error.HTTPError as exc:
                if exc.code != 409 or tentativa == 2:
                    raise
                _pausa(1 + tentativa)

    def desembrulhar(texto: str) -> dict:
        # Streamable HTTP pode responder como SSE: `data: {...}` por linha.
        for linha in texto.splitlines():
            linha = linha.strip()
            if linha.startswith("data:"):
                linha = linha[5:].strip()
            if not linha.startswith("{"):
                continue
            try:
                msg = json.loads(linha)
            except ValueError:
                continue
            if msg.get("id") == 2:
                return msg
        raise RuntimeError("HTTP: resposta sem a mensagem id=2")

    sessao, _ = rpc({"jsonrpc": "2.0", "id": 1, "method": "initialize",
                     "params": {"protocolVersion": PROTOCOL, "capabilities": {},
                                "clientInfo": {"name": "turvez-discovery-gate",
                                               "version": "1"}}})
    _, corpo = rpc({"jsonrpc": "2.0", "id": 2, "method": "tools/call",
                    "params": {"name": "report_schema",
                               "arguments": {"type": "processo"}}}, sessao)
    msg = desembrulhar(corpo)
    if "error" in msg:
        raise RuntimeError(f"report_schema falhou: {msg['error']}")
    conteudo = (msg.get("result") or {}).get("content") or []
    if not conteudo:
        raise RuntimeError("report_schema devolveu resposta vazia")
    texto = conteudo[0].get("text") or ""
    try:
        return json.loads(texto)
    except ValueError:
        inicio, fim = texto.find("{"), texto.rfind("}")
        if inicio >= 0:
            return json.loads(texto[inicio:fim + 1])
        raise RuntimeError("report_schema não devolveu JSON") from None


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

    # Nenhum servidor local. O endpoint público responde `report_schema` sem
    # credencial (está no allowlist anônimo), então isto é o que faz o contrato
    # rodar em CI e em máquina sem checkout.
    url = os.environ.get("DEGUSTIA_MCP_URL", DEFAULT_HTTP_URL)
    if url and os.environ.get("DEGUSTIA_OFFLINE") != "1":
        try:
            return _falar_http(url)
        except Exception as exc:  # noqa: BLE001
            ultimo = exc

    if ultimo:
        raise RuntimeError(str(ultimo))
    raise RuntimeError(
        "degustia indisponível: nenhum servidor local e o endpoint HTTP "
        f"({url or 'desligado'}) não respondeu — aponte DEGUSTIA_MCP_PATH, "
        "DEGUSTIA_MCP_CMD ou DEGUSTIA_MCP_URL"
    )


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
