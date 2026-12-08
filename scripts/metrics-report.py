#!/usr/bin/env python3
"""metrics-report.py — the cycle report for T-04 ("Evoluir").

The problem this solves is a category error, and it is worth naming because it
is the reason the promise usually goes unkept: *containment is not a step*.
`select-cases.py` and `eval-loop.py` evaluate STEP OUTPUT (is the JSON right,
does the label match, does the rubric pass). A cycle report for a service asks a
different question — how many conversations ended without a human — and that
number does not live in the engine's run history. Measuring it there is how a
team ends up reporting step pass-rates while the client asked about deflection.

So a metric declares where its truth lives:

    fonte: engine-runs     ← the run history (works for BOTH engines: this repo
                             already normalizes Windmill jobs into the dagnats
                             shape with windmill-job-to-run.py)
    fonte: external-http   ← the conversation runtime, a BI endpoint, anything
    fonte: manual          ← a number a human types in the report

The third one is not a cop-out: for a 6-week pilot the honest source is often a
person reading a dashboard, and pretending otherwise produces a metric nobody
trusts. What is not allowed is an empty `fonte`.

Output is markdown, never HTML. A cycle report is a working document, and
rendering a client-facing HTML artifact from a tool with someone else's brand
in it is a positioning problem waiting to happen.

Usage:
    ./scripts/metrics-report.py clients/<client>              # imprime
    ./scripts/metrics-report.py clients/<client> --out arq.md
    ./scripts/metrics-report.py clients/<client> --coletar    # busca external-http
"""

from __future__ import annotations

import json
import os
import sys
import urllib.error
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

ARQUIVO = "metrics.yaml"
FONTES = ("engine-runs", "external-http", "manual")


def _yaml():
    try:
        import yaml  # noqa: PLC0415
        return yaml
    except ImportError:
        return None


def carregar(caminho):
    """Lista de métricas do arquivo, ou (None, erro)."""
    yaml = _yaml()
    if yaml is None:
        return None, "PyYAML não instalado (pip install pyyaml)"
    try:
        doc = yaml.safe_load(caminho.read_text(encoding="utf-8"))
    except Exception as exc:  # noqa: BLE001
        return None, f"YAML inválido ({exc})"
    if doc is None:
        return None, "arquivo vazio"
    itens = doc if isinstance(doc, list) else doc.get("metricas") if isinstance(doc, dict) else None
    if not isinstance(itens, list) or not itens:
        return None, "esperado uma lista de métricas (ou `metricas:` com uma lista)"
    return itens, None


def validar(itens):
    erros = []
    obrigatorios = ("id", "definicao", "fonte", "meta")
    vistos = {}
    for i, m in enumerate(itens):
        onde = f"[{i}]"
        if not isinstance(m, dict):
            erros.append(f"{onde}: cada métrica precisa ser um mapa")
            continue
        # id duplicado some do relatório sem aviso (a segunda métrica ganha da
        # primeira), que é a pior forma de perder uma meta.
        chave = str(m.get("id") or "").strip()
        if chave:
            if chave in vistos:
                erros.append(f"{onde} ({chave}): id duplicado (já usado em [{vistos[chave]}])")
            else:
                vistos[chave] = i
        for chave_obr in obrigatorios:
            if chave_obr not in m or str(m.get(chave_obr) or "").strip() == "":
                erros.append(f"{onde}: campo obrigatório ausente: {chave_obr}")
        fonte = str(m.get("fonte") or "").strip()
        if fonte and fonte not in FONTES:
            erros.append(f"{onde} ({m.get('id')}): fonte '{fonte}' inválida "
                         f"(use {' | '.join(FONTES)})")
        if fonte == "external-http" and not m.get("endpoint_secret"):
            erros.append(f"{onde} ({m.get('id')}): fonte external-http exige "
                         f"`endpoint_secret` (NOME do segredo, nunca a URL com token)")
        if fonte == "external-http" and m.get("endpoint"):
            # URL em arquivo versionado é segredo por acidente cedo ou tarde.
            alvo = str(m["endpoint"])
            if "?" in alvo or "@" in alvo or "token" in alvo.lower():
                erros.append(f"{onde} ({m.get('id')}): `endpoint` parece carregar "
                             f"credencial — use `endpoint_secret` e deixe a URL base")
        meta = m.get("meta")
        if meta is not None:
            try:
                float(meta)
            except (TypeError, ValueError):
                erros.append(f"{onde} ({m.get('id')}): `meta` precisa ser número")
        direcao = m.get("direcao")
        if direcao and direcao not in ("maior_melhor", "menor_melhor"):
            erros.append(f"{onde} ({m.get('id')}): `direcao` deve ser "
                         f"maior_melhor | menor_melhor")
    return erros


def _segredo(nome):
    """Valor do segredo por NOME (env primeiro; nunca embutido no YAML)."""
    return os.environ.get(nome)


def coletar_http(metrica, timeout=10):
    """(valor, erro). URL base do segredo; o id da métrica vai como `metrica`."""
    nome = metrica.get("endpoint_secret")
    base = _segredo(str(nome)) if nome else None
    if not base:
        return None, f"segredo {nome} não definido no ambiente"
    url = f"{base.rstrip('/')}?metrica={urllib.parse.quote(str(metrica.get('id')))}"
    try:
        with urllib.request.urlopen(url, timeout=timeout) as resp:  # noqa: S310
            corpo = json.loads(resp.read() or b"{}")
    except (urllib.error.URLError, ValueError, OSError) as exc:
        return None, f"falha ao coletar ({exc})"
    valor = corpo.get("valor") if isinstance(corpo, dict) else None
    return valor, (None if valor is not None else "resposta sem `valor`")


def _fmt(v):
    if v is None:
        return "—"
    if isinstance(v, float):
        return f"{v:.3g}"
    return str(v)


def relatorio(cliente, itens, coletado=True):
    linhas = [
        f"# Ciclo — {cliente}",
        "",
        f"Gerado em {datetime.now(timezone.utc).strftime('%Y-%m-%d %H:%M UTC')}.",
        "",
        "| Métrica | Definição | Meta | Valor | Situação | Fonte |",
        "|---|---|---|---|---|---|",
    ]
    sem_leitura = []
    fora = []
    for m in itens:
        if not isinstance(m, dict):
            continue
        valor = None
        observacao = ""
        fonte = str(m.get("fonte") or "").strip()
        if coletado and fonte == "external-http":
            valor, erro = coletar_http(m)
            if erro:
                observacao = erro
        elif fonte == "manual":
            valor = m.get("valor")
            if valor is None:
                observacao = "aguardando leitura manual"
        else:
            observacao = "ver histórico de runs"
        meta = m.get("meta")
        situacao = "—"
        if valor is not None and meta is not None:
            try:
                v, alvo = float(valor), float(meta)
                melhor_maior = str(m.get("direcao") or "maior_melhor") == "maior_melhor"
                bateu = v >= alvo if melhor_maior else v <= alvo
                situacao = "✅ meta" if bateu else "❌ abaixo"
                if not bateu:
                    fora.append(str(m.get("id")))
            except (TypeError, ValueError):
                situacao = "—"
        if valor is None:
            sem_leitura.append(str(m.get("id")))
        linhas.append(
            f"| {m.get('id')} | {m.get('definicao')} | {_fmt(meta)} | {_fmt(valor)} | "
            f"{situacao} | {fonte}{(' — ' + observacao) if observacao else ''} |"
        )
    linhas.append("")
    if fora:
        linhas.append(f"**Fora da meta:** {', '.join(fora)}. É o insumo da conversa "
                      f"do ciclo — não um veredito sobre o projeto.")
    elif sem_leitura:
        linhas.append(f"**Sem leitura:** {', '.join(sem_leitura)}. Um ciclo sem "
                      f"número é uma reunião de opinião; colete antes de decidir.")
    else:
        linhas.append("**Todas as metas batidas.** O ciclo decide se a meta sobe.")
    return "\n".join(linhas) + "\n"


def main(argv):
    if not argv:
        print(__doc__.strip().splitlines()[0], file=sys.stderr)
        print("uso: metrics-report.py <client-dir> [--out arquivo] [--coletar]", file=sys.stderr)
        return 2
    cliente_dir = Path(argv[0])
    caminho = cliente_dir / ARQUIVO
    if not caminho.is_file():
        print(f"metrics: {caminho} não existe (nada a reportar)")
        return 0
    itens, erro = carregar(caminho)
    if erro:
        print(f"metrics: {erro}", file=sys.stderr)
        return 1
    erros = validar(itens)
    if erros:
        for e in erros:
            print(f"metrics: {e}", file=sys.stderr)
        return 1
    texto = relatorio(cliente_dir.name, itens, coletado="--coletar" in argv)
    if "--out" in argv:
        destino = Path(argv[argv.index("--out") + 1])
        destino.parent.mkdir(parents=True, exist_ok=True)
        destino.write_text(texto, encoding="utf-8")
        print(f"metrics: escrito {destino}")
    else:
        sys.stdout.write(texto)
    return 0


if __name__ == "__main__":
    import urllib.parse  # noqa: PLC0415 - só o caminho HTTP precisa
    sys.exit(main(sys.argv[1:]))
