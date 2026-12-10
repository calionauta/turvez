# What this repo is and where to look. Safe on a machine with no Go toolchain:
# it only reads. `make turvez` builds the read-only router below.
help:
	@echo "turvez — the spine for durable client automations (engine is per client)"
	@echo ""
	@echo "  Read (no toolchain needed)"
	@echo "    docs/README.md      the doc index: what each doc is for, when, and its gate"
	@echo "    llms.txt            the same docs ordered by task (agent entry point)"
	@echo "    AGENTS.md           normative rules for working in this repo"
	@echo "    README.md           quickstart, operator loop, who this is for"
	@echo ""
	@echo "  Route an ask (read-only; it cannot register, run or approve)"
	@echo "    make turvez && ./bin/turvez investigate \"<the ask>\""
	@echo "    ./bin/turvez read docs/browser.md | context clients/<c> | check | docs"
	@echo ""
	@echo "  Gates (need Go and the composes)"
	@echo "    make validate       every engine with source + the decision-tree contract"
	@echo "    go test ./...       structure, tenancy, jq expressions, secrets guard"
	@echo ""
	@echo "  Common"
	@echo "    make up             dagnats engine + embedded NATS + API + console"
	@echo "    make new-client CLIENT=acme"
	@echo "    make edit-secrets CLIENT=acme"
	@echo "    make doctor         diagnose a local install"

# Build the read-only router. /bin is gitignored, so the binary never lands in a
# commit and `make help` keeps working for someone who never builds it.
turvez:
	go build -o bin/turvez ./cmd/turvez

.PHONY: help up down worker register smoke test lint validate tidy new-ops-repo new-client validate-ops register-ops hooks guard-version eval-client eval-client-view eval-loop doctor windmill-check turvez

# Start dagnats (engine + embedded NATS + API + console) and the worker.
up:
	docker compose up --build

down:
	docker compose down

# Run the worker locally against a local `dagnats serve`.
worker:
	go run ./cmd/worker

# Validate then register example workflows (all clients, or one).
register:
	./scripts/register-workflows.sh $(CLIENT)

# Validate every engine in the ops checkout (dagnats + windmill, each only
# when it has source there), then the per-client structural contract.
#   make validate-ops TURVEZ_OPS_DIR=../turvez-ops
# clients-root.sh resolves the ops layout (clients/ or legacy workflows/).
validate-ops:
	: "${TURVEZ_OPS_DIR:?set TURVEZ_OPS_DIR to the private ops checkout}"
	TURVEZ_OPS_DIR=${TURVEZ_OPS_DIR} ./scripts/validate.sh
	WORKFLOWS_DIR=$$(TURVEZ_OPS_DIR=${TURVEZ_OPS_DIR} ./scripts/clients-root.sh) go test ./clients/ -timeout 300s

register-ops:
	: "${TURVEZ_OPS_DIR:?set TURVEZ_OPS_DIR to the private ops checkout}"
	WORKFLOWS_DIR=$$(TURVEZ_OPS_DIR=${TURVEZ_OPS_DIR} ./scripts/clients-root.sh) ./scripts/register-workflows.sh $(CLIENT)

new-ops-repo:
	./scripts/new-ops-repo.sh $(DEST)

new-client:
	./scripts/new-client.sh $(CLIENT)

# Safe decrypt-edit-encrypt cycle for one client's secrets.
edit-secrets:
	./scripts/edit-secrets.sh $(CLIENT)

# Per-client eval (cases generated from that client's run history).
# EVAL_DIR resolves both layouts: clients/<client>/evals (phase 3) and
# evals/<client> (legacy phase 1).
eval-client:
	: "${TURVEZ_OPS_DIR:?set TURVEZ_OPS_DIR}"; : "${CLIENT:?set CLIENT}"
	cd "$$(./scripts/eval-dir.sh $(CLIENT))" && npx -y promptfoo@latest eval -c promptfooconfig.yaml --no-cache -o results.json

eval-client-view:
	: "${TURVEZ_OPS_DIR:?set TURVEZ_OPS_DIR}"; : "${CLIENT:?set CLIENT}"
	cd "$$(./scripts/eval-dir.sh $(CLIENT))" && npx -y promptfoo@latest view -n -p 15500

# One command: ingest run history, label, evaluate, summarize.
eval-loop:
	: "${TURVEZ_OPS_DIR:?set TURVEZ_OPS_DIR}"; : "${CLIENT:?set CLIENT}"
	python3 scripts/eval-loop.py --dir "$$(./scripts/eval-dir.sh $(CLIENT))" --include-ok 3

# Wiring health: ports, NATS target, workers, stuck runs, console, eval tooling.
doctor:
	./scripts/doctor.sh

# Lint Windmill clients (no worker needed). Fails if wmill is missing.
windmill-check:
	./scripts/check-windmill.sh

# Structural gate for the default engine (no server needed).
executor-check:
	./scripts/check-executor.sh

# Prove that gate's checks actually fire: one planted defect per check.
executor-gate-test:
	./scripts/test-check-executor.sh

# Install local hooks: pre-commit recipe scan + commit-msg convention check.
hooks:
	./scripts/install-hooks.sh

# Refuse a 1.x manifest until a human explicitly promotes the project.
guard-version:
	./scripts/guard-version.sh

# End-to-end smoke path (register + start run + print status).
smoke:
	./scripts/smoke-test.sh

test:
	go test ./... -timeout 300s

lint:
	golangci-lint run ./... 2>/dev/null || go vet ./...

# Validate every engine in this checkout: dagnats recipes and Windmill flows.
# Each gate is skipped when its engine has no source, so a Windmill-only ops
# repo passes without installing dagnats (and vice versa). Structural rules
# (client.yaml, engine dir matches the manifest) are `go test ./clients/`.
validate:
	./scripts/validate.sh
	./scripts/test-check-executor.sh
	./scripts/test-decisions.sh
	./scripts/test-readme.sh
	./scripts/test-commit-msg.sh
	python3 scripts/decision-eval.py --check --self-test
	python3 scripts/test-select-cases.py
	./scripts/test-eval-strategies.sh
	./scripts/verify-isolation.sh >/dev/null || { ./scripts/verify-isolation.sh; exit 1; }

tidy:
	go mod tidy
