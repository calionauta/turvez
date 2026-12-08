#!/usr/bin/env python3
"""check-discovery.py — validates the discovery artifacts of a client.

Discovery is a *convention by presence*: if `clients/<client>/discovery/` exists,
it holds the degustia `processo.json` of each respondent plus a divergence report,
and it is validated against degustia's own schema. If the folder does not exist,
this gate does nothing and says nothing — every client that never used discovery
keeps working exactly as before.

Why the folder and not a flag in client.yaml: a flag is config to maintain, and
someone will set it before the artifacts exist. The folder *is* the flag.

Two kinds of failure, deliberately different:

  * degustia is not installed → the gate cannot validate. Loud SKIP, exit 0,
    unless TURVEZ_DISCOVERY_STRICT=1 (CI, where a silent skip is how a contract
    rots). This repo must be usable without degustia.
  * a file is malformed, or collides with its neighbour (two respondents with
    the same key), or is absent where the convention requires it → exit 1.
    Those are real errors in the client's tree, not in our environment.

Layout it accepts:

    clients/<client>/discovery/<respondente>.processo.json   degustia output
    clients/<client>/discovery/DIVERGENCIAS.md               what differed

The name before `.processo.json` is the respondent key; it must be unique, and
it must not be `_` (reserved for fixtures) or start with `_template`.
"""

from __future__ import annotations

import json
import os
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
SUFIXO = ".processo.json"
RELATORIO = "DIVERGENCIAS.md"
ESTRITO = os.environ.get("TURVEZ_DISCOVERY_STRICT") == "1"


def saida(msg, erro=False):
    print(msg, file=sys.stderr if erro else sys.stdout)


def esquema():
    """Schema do processo vindo do degustia, ou (None, motivo)."""
    try:
        proc = subprocess.run([sys.executable, str(HERE / "degustia-schema.py")],
                              capture_output=True, text=True, timeout=120)
    except (OSError, subprocess.TimeoutExpired) as exc:
        return None, f"não foi possível chamar degustia-schema.py ({exc})"
    if proc.returncode != 0:
        return None, (proc.stderr or "").strip() or f"exit {proc.returncode}"
    try:
        return json.loads(proc.stdout), None
    except ValueError as exc:
        return None, f"schema ilegível ({exc})"


# ── validação contra o schema do degustia ─────────────────────────────────
#
# Um subconjunto de JSON Schema, e só o que o degustia emite: type, required,
# properties, additionalProperties:false, $ref/$defs, enum, anyOf. É de
# propósito que não haja dependência de `jsonschema`: o gate é stdlib, como o
# resto de scripts/.

def _resolver(ref, raiz):
    if not ref.startswith("#/"):
        return None
    alvo = raiz
    for parte in ref[2:].split("/"):
        if not isinstance(alvo, dict) or parte not in alvo:
            return None
        alvo = alvo[parte]
    return alvo


def validar(dado, schema, raiz, caminho="", erros=None):
    erros = erros if erros is not None else []
    if not isinstance(schema, dict):
        return erros

    if "$ref" in schema:
        alvo = _resolver(schema["$ref"], raiz)
        if alvo is None:
            erros.append(f"{caminho or '$'}: $ref não resolvido ({schema['$ref']})")
            return erros
        return validar(dado, alvo, raiz, caminho, erros)

    if "anyOf" in schema:
        tentativas = [validar(dado, s, raiz, caminho, []) for s in schema["anyOf"]]
        if not any(not e for e in tentativas):
            erros.append(f"{caminho or '$'}: nenhuma das formas de anyOf aceitou")
        return erros

    if "enum" in schema and dado not in schema["enum"]:
        erros.append(f"{caminho or '$'}: {dado!r} não está em {schema['enum']}")

    tipo = schema.get("type")
    if tipo == "object" and not isinstance(dado, dict):
        erros.append(f"{caminho or '$'}: esperado objeto")
        return erros
    if tipo == "array" and not isinstance(dado, list):
        erros.append(f"{caminho or '$'}: esperado lista")
        return erros
    if tipo == "string" and not isinstance(dado, str):
        erros.append(f"{caminho or '$'}: esperado texto")
    if tipo == "integer" and not isinstance(dado, int):
        erros.append(f"{caminho or '$'}: esperado inteiro")
    if tipo in ("number", "boolean") and not isinstance(dado, (int, float, bool)):
        erros.append(f"{caminho or '$'}: esperado {tipo}")

    if isinstance(dado, dict):
        props = schema.get("properties") or {}
        for req in schema.get("required") or []:
            if req not in dado:
                erros.append(f"{caminho or '$'}: campo obrigatório ausente: {req}")
        if schema.get("additionalProperties") is False:
            for chave in dado:
                if chave not in props:
                    erros.append(f"{caminho or '$'}: campo não previsto no schema: {chave}")
        for chave, sub in props.items():
            if chave in dado:
                validar(dado[chave], sub, raiz, f"{caminho}.{chave}" if caminho else chave, erros)

    if isinstance(dado, list):
        item = schema.get("items")
        if isinstance(item, dict):
            for i, valor in enumerate(dado):
                validar(valor, item, raiz, f"{caminho}[{i}]", erros)
    return erros


def _schema_util(esquema_json):
    """O `report_schema` embrulha o JSON Schema em {ok, type, schema}."""
    if isinstance(esquema_json, dict) and isinstance(esquema_json.get("schema"), dict):
        return esquema_json["schema"]
    return esquema_json


def main(argv):
    raiz = Path(argv[0] if argv else os.environ.get("TURVEZ_OPS_DIR") or Path.cwd())
    clientes_dir = raiz / "clients"
    if not clientes_dir.is_dir():
        clientes_dir = raiz
    if not clientes_dir.is_dir():
        saida(f"discovery: {clientes_dir} não existe — nada a checar")
        return 0

    pastas = sorted(p for p in clientes_dir.iterdir()
                    if p.is_dir() and (p / "discovery").is_dir()
                    and not p.name.startswith("_"))
    if not pastas:
        saida("discovery: nenhum cliente com discovery/ (nada a validar)")
        return 0

    esquema_json, motivo = esquema()
    if esquema_json is None:
        if ESTRITO:
            saida(f"discovery: {len(pastas)} cliente(s) com discovery/ mas o schema "
                  f"do degustia não está disponível ({motivo}) — modo estrito", erro=True)
            return 1
        saida(f"discovery: PULADO — {len(pastas)} cliente(s) com discovery/, mas o "
              f"schema do degustia não está disponível ({motivo}).")
        saida("discovery: instale/aponte o degustia (DEGUSTIA_MCP_PATH) ou rode "
              "com TURVEZ_DISCOVERY_STRICT=1 para exigir.")
        return 0

    schema = _schema_util(esquema_json)
    falhas = 0
    for pasta in pastas:
        cliente = pasta.name
        disc = pasta / "discovery"
        arquivos = sorted(disc.glob(f"*{SUFIXO}"))
        # `_template` e arquivos com prefixo `_` são fixtures, não respondentes.
        arquivos = [a for a in arquivos if not a.name.startswith("_")]

        if not arquivos:
            saida(f"discovery: {cliente}: pasta discovery/ sem nenhum *{SUFIXO}", erro=True)
            falhas += 1
            continue

        vistos: dict[str, str] = {}
        for arquivo in arquivos:
            respondente = arquivo.name[: -len(SUFIXO)]
            if respondente in vistos:
                saida(f"discovery: {cliente}: respondente duplicado "
                      f"'{respondente}' ({vistos[respondente]} e {arquivo.name})", erro=True)
                falhas += 1
            vistos[respondente] = arquivo.name

            try:
                dado = json.loads(arquivo.read_text(encoding="utf-8"))
            except (ValueError, OSError) as exc:
                saida(f"discovery: {cliente}/{arquivo.name}: JSON inválido ({exc})", erro=True)
                falhas += 1
                continue

            erros = validar(dado, schema, schema)
            if erros:
                for e in erros[:10]:
                    saida(f"discovery: {cliente}/{arquivo.name}: {e}", erro=True)
                if len(erros) > 10:
                    saida(f"discovery: {cliente}/{arquivo.name}: ... e mais "
                          f"{len(erros) - 10} erro(s)", erro=True)
                falhas += 1
            else:
                saida(f"  ok {cliente}/discovery/{arquivo.name}")

        # Só um respondente: não há divergência a relatar, e exigir um arquivo
        # vazio treinaria todo mundo a criar o arquivo sem conteúdo.
        if len(arquivos) > 1 and not (disc / RELATORIO).is_file():
            saida(f"discovery: {cliente}: {len(arquivos)} respondentes e nenhum "
                  f"{RELATORIO} — a divergência entre visões é entregável, não ruído", erro=True)
            falhas += 1
        elif (disc / RELATORIO).is_file():
            if not (disc / RELATORIO).read_text(encoding="utf-8").strip():
                saida(f"discovery: {cliente}/{RELATORIO} está vazio", erro=True)
                falhas += 1

    if falhas:
        saida(f"discovery: FALHOU ({falhas} problema(s))", erro=True)
        return 1
    saida(f"discovery: ok ({len(pastas)} cliente(s) com discovery/)")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
