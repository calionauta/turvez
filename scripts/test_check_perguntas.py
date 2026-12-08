#!/usr/bin/env python3
"""test_check_perguntas.py — red-proof for `check-perguntas.py`.

A gate that never fails is decoration. This one refuses a client whose
**blocking** proposal questions are still open, which means the gate itself
must be proven to distinguish four states that all look like "a YAML file
exists":

  * a blocking question open            -> refuses
  * a blocking question answered        -> accepts
  * a blocking question demoted to
    `premissa`                          -> accepts (the word has a meaning)
  * an id that is not in the instrument -> refuses (this is the rule that keeps
    the instrument fixed instead of decaying into a per-client prompt)

Plus the two failures that look fine in review: `respondida` with an empty
answer, and a respondent with no date.

Run directly (`python3 scripts/test_check_perguntas.py`) or from
`scripts/test-decisions.sh`.
"""

from __future__ import annotations

import sys
import tempfile
from pathlib import Path

RAIZ = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(RAIZ / "scripts"))

import importlib.util  # noqa: E402

spec = importlib.util.spec_from_file_location(
    "check_perguntas", RAIZ / "scripts" / "check-perguntas.py"
)
check = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check)

FALHAS = []


def main():
    base = [
        {"id": "T1", "status": "aberta", "resposta": ""},
        {"id": "G1", "status": "aberta", "resposta": ""},
        {"id": "L1", "status": "aberta", "resposta": ""},
    ]

    tmp = tempfile.mkdtemp()
    raiz = Path(tmp)
    (raiz / "clients" / "acme" / "discovery").mkdir(parents=True)
    destino = raiz / "clients" / "acme" / "discovery" / "perguntas.yaml"
    import yaml

    import contextlib
    import io

    def rodar(root):
        """Gate exit code, without its echo on stdout (the test speaks by exit code)."""
        with contextlib.redirect_stdout(io.StringIO()), \
             contextlib.redirect_stderr(io.StringIO()):
            return check.main([str(root)])

    def escrever(perguntas, respondentes=None):
        destino.write_text(
            yaml.safe_dump(
                {
                    "respondentes": respondentes
                    if respondentes is not None
                    else [{"audiencia": "it", "nome": "coord", "data": "2026-12-08"}],
                    "perguntas": perguntas,
                },
                allow_unicode=True,
                sort_keys=False,
            ),
            encoding="utf-8",
        )

    # 1. a blocking question open -> refuses
    escrever(base)
    obtido = rodar(raiz)
    if obtido == 0:
        FALHAS.append("blocking open: accepted (should refuse)")
    else:
        print("  ok blocking open -> refuses")

    # 2. todas respondidas -> aceita
    escrever([{**i, "status": "respondida", "resposta": "sim"} for i in base])
    if rodar(raiz) != 0:
        FALHAS.append("all answered: refused (should accept)")
    else:
        print("  ok all answered -> accepts")

    # 3. blocking demoted to premise -> accepts (that is what the word means)
    escrever([{**i, "status": "premissa", "resposta": ""} for i in base])
    if rodar(raiz) != 0:
        FALHAS.append("demoted to premise: refused (should accept)")
    else:
        print("  ok blocking as premise -> accepts")

    # 4. an id outside the instrument -> refuses
    escrever([*base, {"id": "T9", "status": "respondida", "resposta": "x"}])
    if rodar(raiz) == 0:
        FALHAS.append("invented id: accepted (should refuse)")
    else:
        print("  ok id outside the instrument -> refuses")

    # 5. respondida with an empty answer -> refuses
    escrever([{"id": "T1", "status": "respondida", "resposta": "  "}])
    if rodar(raiz) == 0:
        FALHAS.append("empty resposta: accepted (should refuse)")
    else:
        print("  ok respondida with empty answer -> refuses")

    # 6. respondent without a date -> refuses
    escrever(
        [{"id": "T1", "status": "respondida", "resposta": "sim"}],
        respondentes=[{"audiencia": "it", "nome": "coord", "data": ""}],
    )
    if rodar(raiz) == 0:
        FALHAS.append("respondent without date: accepted (should refuse)")
    else:
        print("  ok respondent without date -> refuses")

    # 7. ausência do arquivo -> nada a validar, exit 0
    vazio = Path(tempfile.mkdtemp())
    (vazio / "clients" / "acme").mkdir(parents=True)
    if rodar(vazio) != 0:
        FALHAS.append("client without perguntas.yaml: refused (should be a no-op)")
    else:
        print("  ok client without perguntas.yaml -> no-op")

    # 8. `_template` with its blocking questions open -> no-op (o template nasce assim)
    tpl = Path(tempfile.mkdtemp())
    (tpl / "clients" / "_template" / "discovery").mkdir(parents=True)
    (tpl / "clients" / "_template" / "discovery" / "perguntas.yaml").write_text(
        (RAIZ / "clients" / "_template" / "discovery" / "perguntas.yaml").read_text(
            encoding="utf-8"
        ),
        encoding="utf-8",
    )
    if rodar(tpl) != 0:
        FALHAS.append("_template: refused (should be exempt)")
    else:
        print("  ok _template exempt")

    if FALHAS:
        for f in FALHAS:
            print(f"FAIL: {f}", file=sys.stderr)
        print(f"test_check_perguntas: {len(FALHAS)} failure(s)", file=sys.stderr)
        return 1
    print("test_check_perguntas: ok (8 scenarios)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
