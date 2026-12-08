#!/usr/bin/env bash
# check-client-artifacts.sh — one entry point for the "convention by presence"
# gates: `discovery/` and `decision-tree.yaml` under clients/<client>/.
#
# One wrapper, not two, because the two checks answer the same question ("are
# the discovery artefacts real?") and differ only in which validator runs. Both
# are no-ops for a client that never ran an interview, which is why they can sit
# in `make validate` without touching existing clients.
#
# Usage:
#   ./scripts/check-client-artifacts.sh                # ops root from TURVEZ_OPS_DIR or cwd
#   ./scripts/check-client-artifacts.sh ../turvez-ops
#   TURVEZ_DISCOVERY_STRICT=1 ./scripts/check-client-artifacts.sh   # CI: SKIP -> failure
#
# Individual checks:
#   ./scripts/check-client-artifacts.sh --discovery
#   ./scripts/check-client-artifacts.sh --decision-tree
#   ./scripts/check-client-artifacts.sh --perguntas
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"

if ! command -v python3 >/dev/null 2>&1; then
  echo "client-artifacts: python3 is missing, cannot validate discovery artefacts" >&2
  exit 1
fi

qual=""
case "${1:-}" in
  --discovery)     qual="discovery";     shift ;;
  --decision-tree) qual="decision-tree"; shift ;;
  --perguntas)     qual="perguntas";     shift ;;
esac

ROOT="${1:-${TURVEZ_OPS_DIR:-$(cd "$HERE/.." && pwd)}}"
rc=0

if [ -z "$qual" ] || [ "$qual" = "discovery" ]; then
  python3 "$HERE/check-discovery.py" "$ROOT" || rc=1
fi
if [ -z "$qual" ] || [ "$qual" = "decision-tree" ]; then
  python3 "$HERE/check-decision-tree.py" "$ROOT" || rc=1
fi
if [ -z "$qual" ] || [ "$qual" = "perguntas" ]; then
  python3 "$HERE/check-perguntas.py" "$ROOT" || rc=1
fi

exit "$rc"
