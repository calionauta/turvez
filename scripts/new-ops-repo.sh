#!/usr/bin/env bash
# Scaffold a private data-only ops repo (turvez-ops).
#
# Usage:
#   ./scripts/new-ops-repo.sh <path> [--github-private]
#
# What it creates (no Go code — engine stays in this template checkout):
#   <path>/TURVEZ_PIN                  # pins template SHA + dagnats version
#   <path>/AGENTS.md                   # ops-specific agent rules
#   <path>/README.md                   # what lives here, operator loop
#   <path>/.github/workflows/contract.yml  # CI: template tests @TURVEZ_PIN vs this repo
#   <path>/clients/personal/           # your own namespace (from template)
#   <path>/clients/ops/                # platform overlay, watchdog included
#   <path>/env/personal.env.example    # secret NAMES template
#   <path>/secrets/README.md           # ciphertext-only reminder
#   <path>/docker-compose.override.yml # CLIENT_ID + age mounts
#   <path>/.gitignore                  # env/*.env, *.age.key
#
# Real clients are added later with ./scripts/new-client.sh <client>
# (run inside the ops repo, or with TURVEZ_OPS_DIR set).
set -euo pipefail

[ -n "${1:-}" ] || { echo "Usage: new-ops-repo.sh <path> [--github-private] (local-only unless flagged)" >&2; exit 1; }
DEST="$1"
GH=0
[ "${2:-}" = "--github-private" ] && GH=1

# Fail fast: --github-private pushes to GitHub at the end; without gh the
# scaffold would be left half-handed with a confusing auth error.
if [ "$GH" -eq 1 ] && ! command -v gh >/dev/null; then
  echo "gh CLI not found (needed for --github-private)" >&2
  echo "install: https://cli.github.com/ (brew install gh), then re-run; or drop the flag for a local-only scaffold" >&2
  exit 1
fi

TEMPLATE_DIR="$(cd "$(dirname "$0")/.." && pwd)"
[ -f "$TEMPLATE_DIR/go.mod" ] || { echo "run from the turvez template checkout" >&2; exit 1; }
[ -e "$DEST" ] && { echo "already exists: $DEST" >&2; exit 1; }

REF="$(git -C "$TEMPLATE_DIR" describe --tags --exact-match 2>/dev/null || git -C "$TEMPLATE_DIR" rev-parse HEAD 2>/dev/null || echo "unknown")"
DAGNATS_V="$(cd "$TEMPLATE_DIR" && go list -m -f '{{.Version}}' github.com/danmestas/dagnats 2>/dev/null || echo "v0.0.32")"

mkdir -p "$DEST/clients/personal/automation/dagnats" "$DEST/clients/ops/automation/dagnats" "$DEST/env" "$DEST/secrets"

cat > "$DEST/TURVEZ_PIN" <<EOF
# Pinned engine source. Worker image builds from this turvez ref only.
TURVEZ_REF=$REF
DAGNATS_VERSION=$DAGNATS_V
EOF

cat > "$DEST/.gitignore" <<'EOF'
# Real values — never commit
env/*.env
.env
*.age.key
*identity*.txt
# Secret NAMES are documentation, not secrets: re-include the examples, because a
# common global ignore (`*.env.*` in core.excludesFile) would otherwise swallow
# them and silently drop the only file that says which secrets exist.
!env/*.env.example
# Editor / OS noise
.DS_Store
.idea/
.vscode/
*.swp
__pycache__/
*.pyc
# Local agent memory
.engram/
EOF

cat > "$DEST/AGENTS.md" <<'EOF'
# AGENTS.md — turvez-ops (private data repo)

## Fast path (90% of engagements)

Do these five things before reading anything else. Only open the playbook's
detail files when a step actually fails or the client is unusual.

```bash
export TURVEZ_CHECKOUT=~/Development/turvez TURVEZ_OPS_DIR=$PWD
$TURVEZ_CHECKOUT/scripts/new-client.sh <client>        # scaffolds the client manifest (default engine: executor)
# ... write flows under clients/<client>/automation/windmill/<flow>/
$TURVEZ_CHECKOUT/scripts/validate.sh                   # lint + contract + isolation
OPS=$PWD; cd $TURVEZ_CHECKOUT && WORKFLOWS_DIR=$OPS/clients go test ./clients/
# ... then propose the deploy commands and WAIT (see Confirm policy)
```

The ops repo has no `scripts/` of its own — every script is invoked from
`$TURVEZ_CHECKOUT` with `TURVEZ_OPS_DIR` pointing here.

Executor is the default: an app under `automation/executor/apps/<app>/`, holding
its own accounts, with no broker and no Postgres to operate. Every other engine is
an exception and needs the operator's explicit go-ahead — state the criterion,
state the cost, ask, then record it:

- `dagnats` when the contract forbids code an agent wrote from running at runtime.
- `windmill` when someone other than us operates a form/dashboard, or step replay
  is required.
- `dagu` for a recurrent shell job (level 2 only).

## Playbook

The consulting playbook is the **turvez skill**: `skills/turvez/SKILL.md` in the
template checkout at `TURVEZ_PIN`. Load it when the fast path above does not
cover the situation — a new engine, an eval loop, client intake, or anything
ambiguous. Everything below is repo shape; the skill is the how.

## Repo type

Data-only. No Go code. Engine = turvez template at `TURVEZ_PIN`.
Validate from the template checkout (go needs its module context):
`OPS=$PWD; cd $TURVEZ_CHECKOUT && WORKFLOWS_DIR=$OPS/clients go test ./clients/`.

## Layout

- `clients/<client>/README.md` — fieldbook (copy from `clients/_template/FIELDBOOK.md`).
- `clients/<client>/automation/executor/apps/<app>/` — **the default**: one app =
  one deploy. `index.ts` is the entry point, `package.json` is required.
- `clients/<client>/automation/windmill/<flow>/` — exception: flows, `flow.yaml` + scripts.
- `clients/<client>/automation/dagnats/*.json` — exception: recipes, names `<client>.<wf>`, triggers `<client>-…`.
- `clients/<client>/client.yaml` — engine, runtime, target. **Executor is the
  default** (`engines.json`); another engine is chosen with `--engine=<name>` when
  the criteria in `docs/client-spine.md#choosing-the-engine` say so, and only after
  confirming the reason with the operator.
- `env/<client>.env.example` — secret NAMES (commit); `env/<client>.env` — values (never).
- `secrets/<client>/env.age` — ciphertext (commit with -f); `secrets/<client>/.recipients` — age pubkeys.

## Rules

- Secrets by NAME in JSON/flows. Never values.
- One **execution engine** per client. A client with two engine directories fails
  the contract test on purpose. Credentials are a separate layer: the default app
  holds its own accounts, and a broker is added only when the credential must live
  outside the runtime.
- `TURVEZ_CHECKOUT` env points at the template clone (validate/register/smoke run from there).
- Never push this repo to a public remote.

## Commands

```bash
export TURVEZ_CHECKOUT=~/Development/turvez TURVEZ_OPS_DIR=$PWD
$TURVEZ_CHECKOUT/scripts/new-client.sh <client>              # default engine: executor
$TURVEZ_CHECKOUT/scripts/new-client.sh <client> --engine=dagnats  # exception
OPS=$PWD; cd $TURVEZ_CHECKOUT && WORKFLOWS_DIR=$OPS/clients go test ./clients/
./scripts/verify-isolation.sh                                # where does each client run?
$TURVEZ_CHECKOUT/scripts/extract-client.py <client>          # package for its own host
```
EOF

cat > "$DEST/README.md" <<'EOF'
# turvez-ops — private client automations

Data repo. Engine lives in the public `turvez` template pinned at `TURVEZ_PIN`.
Git here is source of truth; dagnats KV is a deploy target.

```bash
export TURVEZ_CHECKOUT=~/Development/turvez TURVEZ_OPS_DIR=$PWD
$TURVEZ_CHECKOUT/scripts/setup.sh                 # check prereqs
$TURVEZ_CHECKOUT/scripts/new-client.sh acme       # scaffold clients/acme/
cd $TURVEZ_CHECKOUT && WORKFLOWS_DIR=$TURVEZ_OPS_DIR/clients go test ./clients/
cd $TURVEZ_CHECKOUT && WORKFLOWS_DIR=$TURVEZ_OPS_DIR/clients ./scripts/register-workflows.sh acme
```
EOF

# Seed personal + ops overlays from the template (examples, safe to commit).
# ops/dlq-watchdog.json ships enabled: fresh ops repos keep the silent-DLQ
# layer (AGENTS.md) from day one; disable per client via trigger disable.
cp "$TEMPLATE_DIR/clients/personal/README.md" "$DEST/clients/personal/README.md" 2>/dev/null || cp "$TEMPLATE_DIR/workflows/personal/README.md" "$DEST/clients/personal/README.md" 2>/dev/null || true
cp "$TEMPLATE_DIR/clients/personal/automation/dagnats/ping.json" "$DEST/clients/personal/automation/dagnats/ping.json" 2>/dev/null || cp "$TEMPLATE_DIR/workflows/personal/ping.json" "$DEST/clients/personal/automation/dagnats/ping.json" 2>/dev/null || true
cp "$TEMPLATE_DIR/clients/ops/README.md" "$DEST/clients/ops/README.md" 2>/dev/null || cp "$TEMPLATE_DIR/workflows/ops/README.md" "$DEST/clients/ops/README.md" 2>/dev/null || true
cp "$TEMPLATE_DIR/clients/ops/automation/dagnats/dlq-watchdog.json" "$DEST/clients/ops/automation/dagnats/dlq-watchdog.json" 2>/dev/null || cp "$TEMPLATE_DIR/workflows/ops/dlq-watchdog.json" "$DEST/clients/ops/automation/dagnats/dlq-watchdog.json" 2>/dev/null || true
cp "$TEMPLATE_DIR/env/personal.env.example" "$DEST/env/personal.env.example" 2>/dev/null || true

# Manifests for the seeded clients. `go test ./clients/` (TestClientManifests)
# requires a client.yaml per folder, so a seeded client without one fails the
# ops contract CI on the first push. Both seeded folders run on dagnats today
# (the watchdog and ping.json are dagnats recipes); a Windmill client is added
# with `new-client.sh <client>`, which writes its own manifest.
for seeded in personal ops; do
  if [ ! -f "$DEST/clients/$seeded/client.yaml" ]; then
    cat > "$DEST/clients/$seeded/client.yaml" <<YAML
client: $seeded
engine: dagnats       # this seeded folder ships dagnats recipes
runtime: shared
target:
  nats_url: nats://127.0.0.1:4222
  api_url: http://127.0.0.1:8080
data_class: normal
owner: ${SEED_OWNER:-operator@example.com}
YAML
  fi
done

mkdir -p "$DEST/.github/workflows"
cat > "$DEST/.github/workflows/contract.yml" <<'EOF'
# Ops contract CI: template tests (pinned by TURVEZ_PIN) against this repo.
# Single source of truth = TURVEZ_PIN file; no SHA mirrored anywhere else.
name: contract
on: [push, pull_request]
jobs:
  validate:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
        with: { path: ops }
      - uses: actions/checkout@v4
        with: { repository: calionauta/turvez, path: turvez }
      - uses: actions/setup-go@v5
        with: { go-version: '1.27' }
      - name: Install the engine CLIs this ops repo actually needs
        # The pin comes from the pinned template's go.mod, never a literal here:
        # a SHA/version copied into this file would drift from TURVEZ_PIN.
        # dagnats is installed only when the ops repo actually has
        # dagnats recipes; a Windmill-only repo never pays for it.
        working-directory: turvez
        run: |
          if compgen -G "$GITHUB_WORKSPACE/ops/clients/*/automation/dagnats/*.json" >/dev/null; then
            go install github.com/danmestas/dagnats/cmd/dagnats@$(go list -m -f '{{.Version}}' github.com/danmestas/dagnats)
            echo "$(go env GOPATH)/bin" >> $GITHUB_PATH
          fi
          if find "$GITHUB_WORKSPACE/ops/clients" -type d -name windmill -print -quit 2>/dev/null | grep -q .; then
            npm install -g windmill-cli
          fi
      - name: pin template to TURVEZ_PIN
        run: |
          REF="$(awk -F= '/^TURVEZ_REF=/{print $2}' ops/TURVEZ_PIN)"
          git -C turvez fetch origin "$REF" && git -C turvez checkout "$REF"
      - run: WORKFLOWS_DIR=$GITHUB_WORKSPACE/ops/clients go test ./clients/ -timeout 300s
        working-directory: turvez
      - name: Validate every engine present in the ops repo
        # validate.sh skips the dagnats gate when there are no recipes, so a
        # Windmill-only ops repo needs no dagnats install.
        run: TURVEZ_OPS_DIR=$GITHUB_WORKSPACE/ops ./scripts/validate.sh
        working-directory: turvez
EOF

cat > "$DEST/secrets/README.md" <<'EOF'
# secrets/ — ciphertext only, never values
Per-client: `secrets/<client>/env.age` (commit with `git add -f`) +
`.recipients` (age public keys). Edit via template:
`CLIENT=acme make edit-secrets` with `TURVEZ_OPS_DIR=$PWD`, or
`$TURVEZ_CHECKOUT/scripts/edit-secrets.sh acme` (supports TURVEZ_OPS_DIR).
EOF

cat > "$DEST/docker-compose.override.yml" <<'EOF'
# Stage 1/2: one worker serves all clients. Stage 3: set CLIENT_ID=<client>.
services:
  worker:
    environment:
      CLIENT_ID: ${CLIENT_ID:-}
    env_file:
      - path: .env
        required: false
    # volumes:
    #   - ~/.secrets:/run/secrets:ro
EOF

echo "ops repo scaffolded at $DEST (TURVEZ_REF=$REF)"
echo "next:"
echo "  cd $DEST && git init && git add -A && git commit -m 'ops init (turvez $REF)'"
if [ "$GH" -eq 1 ]; then
  (cd "$DEST" && gh repo create --private --source=. --push) && echo "pushed private to GitHub"
else
  echo "  cd $DEST && gh repo create --private --source=. --push   # optional"
fi
echo "  export TURVEZ_CHECKOUT=$TEMPLATE_DIR TURVEZ_OPS_DIR=$DEST"
