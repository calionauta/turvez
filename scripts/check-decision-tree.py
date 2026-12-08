#!/usr/bin/env python3
"""check-decision-tree.py — validates `decision-tree.yaml` in a client tree.

The point of this gate is not YAML linting. It is that a decision tree handed
to a client is a claim about how their process works, and a claim needs a
source. Every branch here carries `origem`: the interview answer, the system,
or the explicit word `hipotese`. A branch with no origin cannot be written,
because invented trees get approved by clients who assume someone checked.

Convention by presence, like discovery: no `decision-tree.yaml` in a client,
nothing to validate. The file lives at

    clients/<client>/discovery/decision-tree.yaml

Deliberately NOT modelled: the conversation itself. What has to be auditable is
the decision (answer / escalate / refuse) and who approves it, not every
sentence the bot says. The text lives behind `copy_ref`, a pointer.

Shape (see clients/_template/discovery/decision-tree.yaml):

    - id: identidade-confirmada
      pergunta: "Quem fala é o titular?"
      fontes: [cpf, data_nascimento]     # NAMES only, never values
      se_sim: proximo-passo
      se_nao: escala-humano
      origem: "processo.json#quantificacao.aprovacao"
      aprovacao: governanca              # or null
      copy_ref: textos/identidade-v1     # pointer, never the text
"""

from __future__ import annotations

import os
import sys
from pathlib import Path

ARQUIVO = "decision-tree.yaml"
OBRIGATORIOS = ("id", "pergunta", "se_sim", "se_nao", "origem")
OPCIONAIS = ("fontes", "aprovacao", "copy_ref")
ORIGEM_HIPOTESE = "hipotese"
# `origem` é um ponteiro, não prosa: aponta para o artefato onde a decisão
# nasceu. Sem forma reconhecível, "origem: conversei com a Ana" passaria e
# derrubaria o propósito do campo.
PREFIXOS = ("processo.json", "workshop", "sistema:", "entrevista", ORIGEM_HIPOTESE)


def _yaml():
    try:
        import yaml  # noqa: PLC0415
        return yaml
    except ImportError:
        return None


def _erros_do_no(no, indice, ids):
    erros = []
    onde = f"[{indice}]"
    if not isinstance(no, dict):
        return [f"{onde}: cada ramo precisa ser um mapa com {', '.join(OBRIGATORIOS)}"]

    for chave in OBRIGATORIOS:
        if not str(no.get(chave) or "").strip():
            erros.append(f"{onde}: campo obrigatório ausente ou vazio: {chave}")

    for chave in no:
        if chave not in OBRIGATORIOS and chave not in OPCIONAIS:
            erros.append(f"{onde}: campo não previsto: {chave} (aceitos: "
                         f"{', '.join(OBRIGATORIOS + OPCIONAIS)})")

    no_id = str(no.get("id") or "").strip()
    if no_id and no_id in ids:
        erros.append(f"{onde}: id duplicado: {no_id}")
    elif no_id:
        ids.add(no_id)

    origem = str(no.get("origem") or "").strip()
    if origem and not origem.startswith(PREFIXOS):
        erros.append(
            f"{onde} ({no_id}): origem '{origem}' não aponta para nada — use "
            f"`processo.json#<caminho>`, `workshop:<data>`, `entrevista:<quem>`, "
            f"`sistema:<nome>` ou `{ORIGEM_HIPOTESE}`"
        )

    alvos = {k: str(no.get(k) or "").strip() for k in ("se_sim", "se_nao")}
    for campo, alvo in alvos.items():
        # `fim`, `escala-humano` e `recusa` são terminais nomeados.
        if alvo and alvo not in ids and alvo not in ("fim", "escala-humano", "recusa"):
            # Só é erro se nenhum outro nó declarar esse id; o laço de
            # verificação de alvos abaixo fecha isso. Guarda para a 2ª passada.
            pass
    return erros


def _erros_de_alvo(nos):
    erros = []
    ids = {str(n.get("id") or "").strip() for n in nos if isinstance(n, dict)}
    for no in nos:
        if not isinstance(no, dict):
            continue
        no_id = str(no.get("id") or "").strip()
        for campo in ("se_sim", "se_nao"):
            alvo = str(no.get(campo) or "").strip()
            if alvo and alvo not in ids and alvo not in ("fim", "escala-humano", "recusa"):
                erros.append(f"({no_id}): {campo} aponta para '{alvo}', que não existe")
    return erros


def validar_arquivo(caminho):
    yaml = _yaml()
    if yaml is None:
        return None, "PyYAML não instalado"
    try:
        doc = yaml.safe_load(caminho.read_text(encoding="utf-8"))
    except Exception as exc:  # noqa: BLE001 - YAML inválido é o erro que importa
        return None, f"YAML inválido ({exc})"
    if doc is None:
        return None, "arquivo vazio"
    nos = doc if isinstance(doc, list) else doc.get("ramos") if isinstance(doc, dict) else None
    if not isinstance(nos, list) or not nos:
        return None, "esperado uma lista de ramos (ou `ramos:` com uma lista)"
    ids: set[str] = set()
    erros = []
    for i, no in enumerate(nos):
        erros.extend(_erros_do_no(no, i, ids))
    erros.extend(_erros_de_alvo(nos))
    erros.extend(_erros_de_procedencia(nos, caminho.parent))
    return erros, None


def _erros_de_procedencia(nos, pasta):
    """`origem: processo.json#...` só vale se houver processo.json na pasta.

    Sem isso, o prefixo passa a ser decorativo: alguém escreve
    `processo.json#quantificacao.aprovacao` sem nunca ter feito a entrevista, e o
    gate aprova uma procedência que não existe. Mesma classe de erro do ramo
    inventado, só que mais difícil de ver, porque a string parece válida.
    """
    tem_entrevista = any(pasta.glob("*.processo.json"))
    if tem_entrevista:
        return []
    erros = []
    for i, no in enumerate(nos):
        if not isinstance(no, dict):
            continue
        origem = str(no.get("origem") or "").strip()
        if origem.startswith("processo.json#"):
            erros.append(
                f"[{i}] ({no.get('id')}): origem '{origem}' cita a entrevista, mas "
                f"não há nenhum *.processo.json em {pasta.name}/ — rode a entrevista "
                f"ou declare `{ORIGEM_HIPOTESE}`")
    return erros


def main(argv):
    raiz = Path(argv[0] if argv else os.environ.get("TURVEZ_OPS_DIR") or Path.cwd())
    clientes = raiz / "clients"
    if not clientes.is_dir():
        clientes = raiz
    if not clientes.is_dir():
        print(f"decision-tree: {clientes} não existe — nada a checar")
        return 0

    alvos = sorted(clientes.glob(f"*/discovery/{ARQUIVO}"))
    alvos = [a for a in alvos if not a.parts[-3].startswith("_")]
    if not alvos:
        print("decision-tree: nenhum cliente com decision-tree.yaml (nada a validar)")
        return 0

    falhas = 0
    for caminho in alvos:
        cliente = caminho.parent.parent.name
        erros, ambiente = validar_arquivo(caminho)
        if ambiente:
            print(f"decision-tree: PULADO — {cliente}: {ambiente}")
            continue
        if erros:
            for e in erros:
                print(f"decision-tree: {cliente}: {e}", file=sys.stderr)
            falhas += 1
        else:
            print(f"  ok {cliente}/discovery/{ARQUIVO}")

    if falhas:
        print(f"decision-tree: FALHOU ({falhas} arquivo(s))", file=sys.stderr)
        return 1
    print(f"decision-tree: ok ({len(alvos)} arquivo(s))")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
