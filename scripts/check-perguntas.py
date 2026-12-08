#!/usr/bin/env python3
"""check-perguntas.py — validates `perguntas.yaml` in a client tree.

The point of this gate is not YAML linting. It is that a proposal is a claim
about what can be delivered, and some of those claims cannot be made until
someone answers. A client-facing document that quietly assumes the answer is
how a pilot starts against a premise nobody checked.

Convention by presence, like discovery and decision-tree: no `perguntas.yaml`
in a client, nothing to validate.

The file lives at

    clients/<client>/discovery/perguntas.yaml

and the question text lives in
`skills/turvez/references/proposal-questions.md` — never copied into the
client file. One source: the gate fails on an `id` that is not in the
reference, which is what stops a fixed instrument from decaying back into a
per-client prompt.

Two classes, deliberately different:

  * `bloqueante` still `aberta` -> exit 1. The answer changes the *shape* of
    what is being sold (who builds, where it runs, how long it takes), so
    writing it as an assumption would be inventing a fact.
  * `premissa` still `aberta` -> allowed. The proposal states it, the client
    corrects it, and the correction is the point.

`status: respondida` requires a non-empty `resposta`; an empty answer is not an
answer, and that is the failure mode that looks fine in review.
"""

from __future__ import annotations

import os
import re
import sys
from pathlib import Path

ARQUIVO = "perguntas.yaml"
REFERENCIA = Path("skills/turvez/references/proposal-questions.md")
CLASSES = ("bloqueante", "premissa")
STATUS = ("aberta", "respondida", "premissa")
AUDIENCIAS = ("it", "juridico", "lideranca")
# `T1`, `G2`, `L1` — the three audiences' prefixes.
ID = re.compile(r"^[TGL]\d{1,2}$")


def saida(msg, erro=False):
    print(msg, file=sys.stderr if erro else sys.stdout)


def _yaml():
    try:
        import yaml  # noqa: PLC0415
        return yaml
    except ImportError:
        return None


def classes_da_referencia(raiz: Path):
    """`{id: classe}` lido do markdown: `**T1 — blocking.**` / `**T3 — premise.**`"""
    caminho = raiz / REFERENCIA
    try:
        texto = caminho.read_text(encoding="utf-8")
    except OSError:
        return None
    achados = {}
    for m in re.finditer(r"\*\*([TGL]\d{1,2})\s*[—-]\s*(blocking|premise)\.?\*\*", texto):
        achados[m.group(1)] = "bloqueante" if m.group(2) == "blocking" else "premissa"
    return achados or None


def erro_do_item(item, indice, classes, ids):
    erros = []
    onde = f"perguntas[{indice}]"
    if not isinstance(item, dict):
        return [f"{onde}: each item must be a map with id, status, resposta"]

    pid = str(item.get("id") or "").strip()
    if not pid:
        erros.append(f"{onde}: required field missing: id")
    elif not ID.match(pid):
        erros.append(f"{onde}: id '{pid}' fora do formato (T1, G2, L1)")
    elif pid in ids:
        erros.append(f"{onde}: id duplicado: {pid}")
    elif classes is not None and pid not in classes:
        # The instrument is fixed: a new id goes into the markdown first, or
        # every client reinvents its own questionnaire.
        erros.append(f"{onde}: id '{pid}' is not in {REFERENCIA} — "
                     f"add the question there first")
    if pid:
        ids.add(pid)

    for chave in item:
        if chave not in ("id", "status", "resposta", "observacao"):
            erros.append(f"{onde}: unexpected field: {chave} "
                         f"(accepted: id, status, resposta, observacao)")

    status = str(item.get("status") or "").strip()
    if not status:
        erros.append(f"{onde}: required field missing: status")
    elif status not in STATUS:
        erros.append(f"{onde}: unknown status '{status}' (accepted: {', '.join(STATUS)})")
    elif status == "respondida" and not str(item.get("resposta") or "").strip():
        erros.append(f"{onde} ({pid}): status respondida with an empty resposta — "
                     f"an empty answer is not an answer")

    # The rule the gate is named after.
    if status in ("aberta", "premissa") and classes is not None:
        classe = classes.get(pid)
        if classe == "bloqueante" and status == "aberta":
            erros.append(f"{onde} ({pid}): a blocking question is still open — "
                         f"the proposal cannot be written before this answer "
                         f"(if it becomes a premise, set status to `premissa`)")
    return erros


def main(argv):
    # Two roots, on purpose: `perguntas.yaml` lives in the ops repo (which may
    # be a different checkout), but the *instrument* lives in this repo. Mixing
    # them makes the gate look for the markdown inside the ops repo, where it is
    # not.
    repo = Path(__file__).resolve().parent.parent
    raiz = Path(argv[0]).resolve() if argv else Path(
        os.environ.get("TURVEZ_OPS_DIR") or repo
    )

    yaml = _yaml()
    if yaml is None:
        saida("perguntas: PyYAML missing — cannot read perguntas.yaml", erro=True)
        return 1

    classes = classes_da_referencia(repo)
    if classes is None:
        saida(f"perguntas: {REFERENCIA} missing or with no recognisable questions — "
              f"the instrument does not exist in this checkout", erro=True)
        return 1

    clientes = sorted(p.parent.parent for p in (raiz / "clients").glob(f"*/discovery/{ARQUIVO}"))
    # `_template` and clients with a `_` prefix are fixtures, not real proposals:
    # the template ships with its blocking questions open, which is its correct
    # state.
    clientes = [c for c in clientes if not c.name.startswith("_")]
    if not clientes:
        saida("perguntas: no client with discovery/perguntas.yaml (nothing to validate)")
        return 0

    falhas = 0
    for cliente_dir in clientes:
        cliente = cliente_dir.name
        arquivo = cliente_dir / "discovery" / ARQUIVO
        try:
            dado = yaml.safe_load(arquivo.read_text(encoding="utf-8")) or {}
        except (OSError, yaml.YAMLError) as exc:
            saida(f"perguntas: {cliente}/{ARQUIVO}: YAML inválido ({exc})", erro=True)
            falhas += 1
            continue

        if not isinstance(dado, dict):
            saida(f"perguntas: {cliente}/{ARQUIVO}: esperado um mapa no topo", erro=True)
            falhas += 1
            continue

        for chave in dado:
            if chave not in ("respondentes", "perguntas"):
                saida(f"perguntas: {cliente}: unexpected top-level field: {chave} "
                      f"(aceitos: respondentes, perguntas)", erro=True)
                falhas += 1

        respondentes = dado.get("respondentes") or []
        if not isinstance(respondentes, list):
            saida(f"perguntas: {cliente}: `respondentes` must be a list", erro=True)
            falhas += 1
            respondentes = []
        for i, r in enumerate(respondentes):
            if not isinstance(r, dict):
                saida(f"perguntas: {cliente}: respondentes[{i}] precisa ser um mapa", erro=True)
                falhas += 1
                continue
            aud = str(r.get("audiencia") or "").strip()
            if aud not in AUDIENCIAS:
                saida(f"perguntas: {cliente}: respondentes[{i}].audiencia '{aud}' "
                      f"desconhecida (aceitas: {', '.join(AUDIENCIAS)})", erro=True)
                falhas += 1
            if not str(r.get("data") or "").strip():
                saida(f"perguntas: {cliente}: respondentes[{i}] sem data — "
                      f"an answer without a date is not auditable", erro=True)
                falhas += 1

        itens = dado.get("perguntas")
        if not isinstance(itens, list) or not itens:
            saida(f"perguntas: {cliente}: `perguntas` must be a non-empty list",
                  erro=True)
            falhas += 1
            continue

        # Per-client counter: a failure in one client must not erase this one's
        # `ok` line (the bug the first version had: `if not falhas`).
        erros_cliente = 0
        ids: set[str] = set()
        for i, item in enumerate(itens):
            erros = erro_do_item(item, i, classes, ids)
            for e in erros:
                saida(f"perguntas: {cliente}: {e}", erro=True)
            if erros:
                erros_cliente += 1
        falhas += erros_cliente

        if not erros_cliente:
            respondidas = sum(
                1 for it in itens if isinstance(it, dict) and it.get("status") == "respondida"
            )
            abertas = sum(
                1 for it in itens if isinstance(it, dict) and it.get("status") == "aberta"
            )
            saida(f"  ok {cliente}/discovery/{ARQUIVO} "
                  f"({respondidas} respondida(s), {abertas} aberta(s), "
                  f"{len(itens)} no instrumento)")

    if falhas:
        saida(f"perguntas: FALHOU ({falhas} problema(s))", erro=True)
        return 1
    saida(f"perguntas: ok ({len(clientes)} client(s) with perguntas.yaml)")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
