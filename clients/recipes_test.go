// Package clients verifies the example recipes structurally and by
// executing every embedded jq expression against sample payloads.
//
// This is the contract test for "automation code is workflow JSON":
// if a recipe's expression breaks, this fails without needing NATS.
//
// The package lives in clients/ (phase 3 of docs/client-spine.md) and still
// validates the phase-1 workflows/ layout, so one checkout can hold both
// during a migration.
package clients

import (
	"encoding/json"
	"fmt"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"testing"
	"time"

	"github.com/calionauta/turvez/internal/handlers"
)

var knownTasks = map[string]bool{
	"http.request": true, "transform.json": true, "condition": true,
	"map": true, "delay": true, "notify.webhook": true,
	"notify.slack": true, "notify.telegram": true, "notify.discord": true,
	"request.approval": true, "llm.complete": true, "dlq.check": true,
	"": true, // engine-native steps (sleep/approval) need no task
}

var validOps = map[string]bool{
	"==": true, "!=": true, "<": true, ">": true, "<=": true, ">=": true,
}

type stepDef struct {
	ID        string            `json:"id"`
	Task      string            `json:"task"`
	DependsOn []string          `json:"depends_on"`
	Timeout   any               `json:"timeout"`
	Type      string            `json:"type"`
	Config    map[string]any    `json:"config"`
	SkipIf    *skipIf           `json:"skip_if"`
	Metadata  map[string]string `json:"metadata"`
	OnFailure string            `json:"on_failure"`
}

type skipIf struct {
	StepID string `json:"step_id"`
	Field  string `json:"field"`
	Op     string `json:"op"`
	Value  any    `json:"value"`
}

type workflowFile struct {
	Name     string          `json:"name"`
	Version  string          `json:"version"`
	Steps    []stepDef       `json:"steps"`
	AuxSteps map[string]bool `json:"aux_steps"`
	Triggers []triggerDef    `json:"triggers"`
}

type triggerDef struct {
	ID string `json:"id"`
	// Enabled is *bool because dagnats defaults a missing field to false: a
	// trigger declared without it registers DISABLED and silently never fires
	// (the webhook still answers 200). Pointer lets the contract distinguish
	// "absent" from an explicit false.
	Enabled *bool `json:"enabled"`
	Webhook *struct {
		Path string `json:"path"`
	} `json:"webhook"`
	Cron    any `json:"cron"`
	Subject any `json:"subject"`
}

// recipeRef is one recipe file plus the client folder it belongs to.
// Client drives every tenancy check, so it must be derived from the layout
// (workflows/<client>/ or clients/<client>/automation/dagnats/), never from
// the file's own name.
type recipeRef struct {
	Path   string // filesystem path (relative or absolute)
	Client string // client folder name
}

// workflowsRoot is the WORKFLOWS_DIR override: another checkout's clients
// (or legacy workflows) root, so the template's contract tests can validate a
// private ops repo without copying Go code. Empty = "." (this package's dir).
func workflowsRoot() string {
	if v := os.Getenv("WORKFLOWS_DIR"); v != "" {
		return v
	}
	return "."
}

// resolveRoot anchors a relative WORKFLOWS_DIR at the repo root. `go test`
// runs with the package directory as cwd (clients/ or a legacy workflows/),
// so a value like "clients" or "workflows" must be read from the repo, not
// from inside the package. Absolute paths and paths that already resolve from
// the package dir are returned untouched.
func resolveRoot(root string) string {
	if filepath.IsAbs(root) {
		return root
	}
	if _, err := os.Stat(root); err == nil {
		return root
	}
	if _, err := os.Stat(filepath.Join("..", root)); err == nil {
		return filepath.Join("..", root)
	}
	return root
}

// clientRoots lists the directories that may hold client folders. Both
// layouts are supported side by side: clients/<client>/ (phase 3) and
// workflows/<client>/ (legacy phase 1). WORKFLOWS_DIR may point at either
// root; the sibling root is covered too so one env var validates a whole
// checkout.
func clientRoots() []string {
	if os.Getenv("WORKFLOWS_DIR") == "" {
		// Package dir is clients/; the legacy root is its sibling.
		return []string{".", filepath.Join("..", "workflows")}
	}
	clean := filepath.Clean(resolveRoot(workflowsRoot()))
	switch filepath.Base(clean) {
	case "workflows":
		return []string{clean, filepath.Join(filepath.Dir(clean), "clients")}
	case "clients":
		return []string{clean, filepath.Join(filepath.Dir(clean), "workflows")}
	}
	return []string{clean}
}

// clientFolders returns every client folder in both layouts, regardless of
// whether recipes exist yet (the fieldbook test cares about the folder).
// _template (and the legacy _templates) hold template sources, not a client.
func clientFolders(t *testing.T) []string {
	t.Helper()
	seen := map[string]bool{}
	var dirs []string
	for _, root := range clientRoots() {
		entries, err := filepath.Glob(filepath.Join(root, "*"))
		if err != nil {
			t.Fatal(err)
		}
		for _, d := range entries {
			fi, err := os.Stat(d)
			if err != nil || !fi.IsDir() {
				continue
			}
			switch filepath.Base(d) {
			case "_templates", "_template":
				continue
			}
			abs, err := filepath.Abs(d)
			if err != nil {
				t.Fatal(err)
			}
			if seen[abs] {
				continue
			}
			seen[abs] = true
			dirs = append(dirs, d)
		}
	}
	return dirs
}

// recipeRefs scans both supported layouts under every client root:
//
//	<root>/<client>/*.json                          (phase 1, legacy)
//	<root>/<client>/automation/dagnats/*.json       (phase 3, neutral spine)
//
// _template holds TODO-CLIENT placeholders (validated by `make validate`,
// not by these tests).
func recipeRefs(t *testing.T) []recipeRef {
	t.Helper()
	seen := map[string]bool{}
	var refs []recipeRef
	add := func(path, client string) {
		abs, err := filepath.Abs(path)
		if err != nil {
			t.Fatal(err)
		}
		if seen[abs] {
			return
		}
		seen[abs] = true
		refs = append(refs, recipeRef{Path: path, Client: client})
	}
	for _, root := range clientRoots() {
		// Legacy: recipes sit directly inside the client folder.
		for _, d := range clientFolders(t) {
			if !isUnder(root, d) {
				continue
			}
			matches, err := filepath.Glob(filepath.Join(d, "*.json"))
			if err != nil {
				t.Fatal(err)
			}
			for _, m := range matches {
				add(m, filepath.Base(d))
			}
		}
		// Phase 3: recipes under automation/dagnats/.
		matches, err := filepath.Glob(filepath.Join(root, "*", "automation", "dagnats", "*.json"))
		if err != nil {
			t.Fatal(err)
		}
		for _, m := range matches {
			dagnatsDir := filepath.Dir(m)
			client := filepath.Base(filepath.Dir(filepath.Dir(dagnatsDir)))
			add(m, client)
		}
	}
	if len(refs) == 0 {
		// A checkout whose clients all run a non-dagnats engine has no recipes
		// to check, and that is a legitimate, supported state: Windmill is the
		// default engine (docs/client-spine.md, phase 4). Only a checkout that
		// has a dagnats client with an empty automation/dagnats/ is malformed.
		if !hasDagnatsClient(t) {
			return nil
		}
		t.Fatal("no client recipes found, but a client declares engine: dagnats")
	}
	return refs
}

// hasDagnatsClient reports whether any client folder claims the dagnats engine.
// It reads client.yaml directly so the recipe tests agree with
// TestBrokerProseIsNotABrokerDependency pins the bug that made `new-client.sh`
// produce a client failing its own contract test: the detector matched the word
// "nango" inside comments, so a scaffold that merely *explained* the opt-in
// broker looked like it depended on one. A comment is not a dependency, and a
// real use is.
func TestBrokerProseIsNotABrokerDependency(t *testing.T) {
	dir := t.TempDir()
	write := func(rel, body string) {
		full := filepath.Join(dir, rel)
		if err := os.MkdirAll(filepath.Dir(full), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(full, []byte(body), 0o644); err != nil {
			t.Fatal(err)
		}
	}

	// Prose in every comment style the repo writes: none of these is a dependency.
	write("client.yaml", "# a broker (nango) is opt-in, see docs/access-plane.md\nengine: executor\n")
	write("README.md", "| Field | via Nango integration |\n")
	write("automation/executor/apps/app/index.ts", "// NANGO_HOST is only for the opt-in broker path\n/* nango-connect.sh is how */\n")
	if clientUsesNango(dir) {
		t.Error("a comment mentioning the broker counted as a dependency — that is what made a fresh scaffold fail its own contract test")
	}

	// A real dependency, in the shape the repo actually writes it.
	write("automation/executor/apps/app/index.ts", "const u = `${process.env.NANGO_HOST}/proxy/hubspot`;\n")
	if !clientUsesNango(dir) {
		t.Error("a real Nango proxy URL did not count as a dependency — the test would stop asking for deployment.nango")
	}
}

// TestClientManifests instead of guessing from directory names.
func hasDagnatsClient(t *testing.T) bool {
	t.Helper()
	for _, dir := range clientFolders(t) {
		raw, err := os.ReadFile(filepath.Join(dir, "client.yaml"))
		if err != nil {
			// Phase-1 folders have no manifest; their flat *.json files are
			// already picked up by recipeRefs, so an empty scan here means the
			// folder genuinely holds no recipes.
			continue
		}
		if parseManifest(raw)["engine"] == "dagnats" {
			return true
		}
	}
	return false
}

// isUnder reports whether dir is a direct child of root (both relative or
// both absolute), without shelling out.
func isUnder(root, dir string) bool {
	rootAbs, err := filepath.Abs(root)
	if err != nil {
		return false
	}
	dirAbs, err := filepath.Abs(dir)
	if err != nil {
		return false
	}
	return filepath.Dir(dirAbs) == rootAbs
}

func recipeFiles(t *testing.T) []string {
	t.Helper()
	refs := recipeRefs(t)
	files := make([]string, len(refs))
	for i, r := range refs {
		files[i] = r.Path
	}
	return files
}

// recipeClients maps the stable <client>/<file> key back to its client folder.
func recipeClients(t *testing.T) map[string]string {
	t.Helper()
	out := map[string]string{}
	for _, r := range recipeRefs(t) {
		out[filepath.Join(r.Client, filepath.Base(r.Path))] = r.Client
	}
	return out
}

func loadRecipes(t *testing.T) map[string]workflowFile {
	t.Helper()
	refs := recipeRefs(t)
	out := map[string]workflowFile{}
	for _, r := range refs {
		raw, err := os.ReadFile(r.Path)
		if err != nil {
			t.Fatal(err)
		}
		var wf workflowFile
		if err := json.Unmarshal(raw, &wf); err != nil {
			t.Fatalf("%s: %v", r.Path, err)
		}
		// Stable key: <client>/<file>.json in BOTH layouts, so curated
		// expression fixtures keep working after the phase-3 move.
		key := filepath.Join(r.Client, filepath.Base(r.Path))
		out[key] = wf
	}
	return out
}

// namingConfig is the single source of truth for how workflow names and
// trigger ids are shaped. It lives at the repo root (naming.json) so a
// convention change is one edit plus scripts/rename-workflows.sh.
type namingConfig struct {
	WorkflowNameRegex       string `json:"workflow_name_regex"`
	ClientWorkflowSeparator string `json:"client_workflow_separator"`
	TriggerIDSeparator      string `json:"trigger_id_separator"`
}

func loadNaming(t *testing.T) (namingConfig, *regexp.Regexp) {
	t.Helper()
	raw, err := os.ReadFile("../naming.json")
	if err != nil {
		t.Fatalf("naming.json: %v", err)
	}
	var cfg namingConfig
	if err := json.Unmarshal(raw, &cfg); err != nil {
		t.Fatalf("naming.json: %v", err)
	}
	re, err := regexp.Compile(cfg.WorkflowNameRegex)
	if err != nil {
		t.Fatalf("naming.json workflow_name_regex: %v", err)
	}
	return cfg, re
}

func TestRecipeStructure(t *testing.T) {
	// The same loop also rejects embedded credential values: JSON carries
	// secret NAMES only. ($schema is accepted since dagnats v0.0.26 and is
	// optional; none of these recipes carry it.)
	for _, f := range recipeFiles(t) {
		raw, err := os.ReadFile(f)
		if err != nil {
			t.Fatal(err)
		}
		for _, p := range embeddedSecretPatterns {
			if strings.Contains(string(raw), p) {
				t.Fatalf("%s: looks like an embedded secret value (%q); use secret names only", f, p)
			}
		}
	}
	clients := recipeClients(t)
	for path, wf := range loadRecipes(t) {
		client := clients[path]
		if client == "" {
			t.Fatalf("%s: cannot derive client from path", path)
		}
		t.Run(path, func(t *testing.T) {
			nm, nameRe := loadNaming(t)
			if wf.Name == "" || wf.Version == "" {
				t.Fatal("name and version are required")
			}
			// Tenancy: folder, workflow name, and trigger ids/paths
			// share the <client-id> prefix. No shared names. The separator
			// and the full name shape come from naming.json.
			if !strings.HasPrefix(wf.Name, client+nm.ClientWorkflowSeparator) {
				t.Fatalf("name %q must start with %q%s (folder prefix)",
					wf.Name, client, nm.ClientWorkflowSeparator)
			}
			if !nameRe.MatchString(wf.Name) {
				t.Fatalf("name %q does not match %q (naming.json)",
					wf.Name, nm.WorkflowNameRegex)
			}
			for _, tr := range wf.Triggers {
				if tr.ID == "" {
					t.Fatal("trigger with empty id")
				}
				// dagnats unmarshals a missing `enabled` to false, so a trigger
				// declared without it registers disabled and never fires while
				// still answering 200. Require the field explicitly.
				if tr.Enabled == nil {
					t.Fatalf("trigger %q: add `\"enabled\": true` — without it dagnats registers the trigger disabled and it never fires", tr.ID)
				}
				if !strings.HasPrefix(tr.ID, client+nm.TriggerIDSeparator) {
					t.Fatalf("trigger id %q must start with %q%s",
						tr.ID, client, nm.TriggerIDSeparator)
				}
				if tr.Webhook != nil && !strings.Contains(tr.Webhook.Path, client) {
					t.Fatalf("webhook path %q must contain %q", tr.Webhook.Path, client)
				}
			}
			// A triggered recipe runs unattended, so nobody is watching the
			// console when it fails. `on_failure` is the only in-engine page
			// (docs/alerting.md): without it the run fails silently, and the
			// DLQ watchdog — the layer that covers this — is itself a triggered
			// recipe, so it must obey the rule it enforces.
			if len(wf.Triggers) > 0 {
				pages := false
				for _, s := range wf.Steps {
					if s.OnFailure != "" {
						pages = true
						break
					}
				}
				if !pages {
					t.Fatalf("%s: a triggered recipe must declare `on_failure` on its riskiest step (target listed in aux_steps) — otherwise a failure is silent (docs/alerting.md)", path)
				}
			}
			ids := map[string]bool{}
			auxTargets := map[string]bool{}
			for _, s := range wf.Steps {
				if s.OnFailure != "" {
					auxTargets[s.OnFailure] = true
				}
			}
			for _, s := range wf.Steps {
				if s.ID == "" {
					t.Fatal("step with empty id")
				}
				if ids[s.ID] {
					t.Fatalf("duplicate step id %q", s.ID)
				}
				ids[s.ID] = true
				if !knownTasks[s.Task] {
					t.Fatalf("step %q: unknown task %q", s.ID, s.Task)
				}
				for _, d := range s.DependsOn {
					if !ids[d] && !depExistsLater(wf.Steps, d) {
						t.Fatalf("step %q depends on unknown %q", s.ID, d)
					}
				}
				// Durations accept integer nanoseconds or a Go duration
				// string ("30s") since dagnats v0.0.26; both parse.
				if s.Timeout != nil {
					switch v := s.Timeout.(type) {
					case float64:
					case string:
						if _, err := time.ParseDuration(v); err != nil {
							t.Fatalf("step %q: timeout %q: %v", s.ID, v, err)
						}
					default:
						t.Fatalf("step %q: timeout must be ns or a duration string, got %T", s.ID, v)
					}
				}
				if s.Type == "map" && len(s.DependsOn) != 1 {
					t.Fatalf("map step %q needs exactly one dep", s.ID)
				}
				if s.SkipIf != nil {
					si := s.SkipIf
					found := false
					for _, d := range s.DependsOn {
						if d == si.StepID {
							found = true
						}
					}
					if !found {
						t.Fatalf("step %q: skip_if.step_id must be in depends_on", s.ID)
					}
					if !validOps[si.Op] {
						t.Fatalf("step %q: invalid skip_if op %q", s.ID, si.Op)
					}
				}
				if s.OnFailure != "" {
					if !depExistsLater(wf.Steps, s.OnFailure) && !ids[s.OnFailure] {
						t.Fatalf("step %q: on_failure target %q missing", s.ID, s.OnFailure)
					}
					if !wf.AuxSteps[s.OnFailure] {
						t.Fatalf("step %q: on_failure target %q must be listed in aux_steps (JSON registration does not derive it)", s.ID, s.OnFailure)
					}
				}
				if auxTargets[s.ID] && len(s.DependsOn) > 0 {
					t.Fatalf("step %q: on_failure targets must not have depends_on (engine rejects it)", s.ID)
				}
			}
			if err := checkAcyclic(wf.Steps); err != nil {
				t.Fatal(err)
			}
		})
	}
}

// windmillTargetError is the "did the operator actually say where this runs?"
// check, split out so it can be proven without a Windmill client in the
// template checkout. The manifest records a human answer; the repo never
// infers a target, because the failure mode is pushing one client's flow into
// another workspace.
func windmillTargetError(fields map[string]string) string {
	if fields["base_url"] == "" {
		return "engine: windmill but no target.base_url — record the operator's answer (Cloud or self-hosted), do not infer it"
	}
	if u, err := url.Parse(fields["base_url"]); err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
		return "engine: windmill but target.base_url \"" + fields["base_url"] + "\" is not an http(s) URL"
	}
	if w := fields["workspace"]; w == "" || strings.HasPrefix(w, "TODO") {
		return "engine: windmill but target.workspace is \"" + w + "\" — one workspace per client is the tenancy rule (docs/deployment-profiles.md)"
	}
	return ""
}

// TestDeploymentIsPerLayer pins the onboarding question: Windmill and Nango are
// answered separately, and "not recorded" is a failure, not a default.
func TestDeploymentIsPerLayer(t *testing.T) {
	ok := map[string]string{"windmill": "cloud", "nango": "self_hosted"}
	if msg := deploymentError(ok, "windmill", true); msg != "" {
		t.Fatalf("cloud engine + self-hosted broker rejected: %s", msg)
	}
	reverse := map[string]string{"windmill": "self_hosted", "nango": "cloud"}
	if msg := deploymentError(reverse, "windmill", true); msg != "" {
		t.Fatalf("self-hosted engine + cloud broker rejected: %s", msg)
	}
	// A dagnats client does not declare Windmill, but still declares Nango.
	if msg := deploymentError(map[string]string{"nango": "cloud"}, "dagnats", true); msg != "" {
		t.Fatalf("declared broker rejected: %s", msg)
	}
	if msg := deploymentError(map[string]string{"nango": "cloud"}, "dagnats", false); msg != "" {
		t.Fatalf("a client that never touches Nango was asked to declare it: %s", msg)
	}
	// The default engine holds its own accounts: it declares where IT runs and is
	// never asked about a broker. Scaffolding one is the substrate this default
	// exists to remove (scripts/new-client.sh only copies nango/ when a broker
	// layer was actually chosen).
	if msg := deploymentError(map[string]string{"executor": "self_hosted"}, "executor", false); msg != "" {
		t.Fatalf("default engine with its own accounts was asked about a broker: %s", msg)
	}
	// An explicit broker on a default-engine client is allowed — the access
	// plane is a decision — but then it must be recorded like any other layer.
	if msg := deploymentError(map[string]string{"executor": "cloud", "nango": "cloud"}, "executor", true); msg != "" {
		t.Fatalf("default engine with an opt-in broker rejected: %s", msg)
	}
	if msg := deploymentError(map[string]string{"nango": "cloud"}, "executor", true); msg == "" {
		t.Fatal("default engine declared no hosting at all and was accepted")
	}
	for _, bad := range []struct {
		fields map[string]string
		engine string
		nango  bool
	}{
		{map[string]string{"nango": "cloud"}, "windmill", true},
		{map[string]string{"windmill": "cloud"}, "windmill", true},
		{map[string]string{"windmill": "cloud", "nango": "both"}, "windmill", true},
		{map[string]string{"windmill": "TODO-CLIENT", "nango": "cloud"}, "windmill", true},
		{map[string]string{}, "executor", false},
		{map[string]string{"executor": "both"}, "executor", false},
	} {
		if msg := deploymentError(bad.fields, bad.engine, bad.nango); msg == "" {
			t.Fatalf("unrecorded/invalid hosting accepted: %#v", bad.fields)
		}
	}
}

// TestWindmillTargetIsRecorded pins the rule above on manifests, not on a
// checkout: a Cloud client and a self-hosted client are equally valid answers,
// but silence is not one.
func TestWindmillTargetIsRecorded(t *testing.T) {
	base := map[string]string{
		"engine":    "windmill",
		"base_url":  "https://cloud.windmill.dev",
		"workspace": "acme",
	}
	if err := windmillTargetError(base); err != "" {
		t.Fatalf("explicit cloud target rejected: %s", err)
	}
	selfHosted := map[string]string{
		"engine":    "windmill",
		"base_url":  "https://windmill.acme.internal",
		"workspace": "acme",
	}
	if err := windmillTargetError(selfHosted); err != "" {
		t.Fatalf("explicit self-hosted target rejected: %s", err)
	}
	for _, missing := range []map[string]string{
		{"engine": "windmill", "workspace": "acme"},
		{"engine": "windmill", "base_url": "cloud.windmill.dev", "workspace": "acme"},
		{"engine": "windmill", "base_url": "https://cloud.windmill.dev"},
		{"engine": "windmill", "base_url": "https://cloud.windmill.dev", "workspace": "TODO-CLIENT"},
	} {
		if err := windmillTargetError(missing); err == "" {
			t.Fatalf("unconfirmed target accepted: %#v", missing)
		}
	}
}

// hostingChoice validates one layer's answer. Empty is not a default: the
// operator says cloud or self_hosted, per layer, at client onboarding.
func hostingChoice(layer, value string) string {
	switch value {
	case "", "TODO-CLIENT":
		return "deployment." + layer + " is not recorded — the operator answers cloud or self_hosted; the repo never infers it"
	case "cloud", "self_hosted":
		return ""
	default:
		return "deployment." + layer + ` is "` + value + `" — must be cloud or self_hosted`
	}
}

// deploymentError keeps each layer separate on purpose: a client can run its
// engine on Cloud and its broker on the client's own host (or the reverse). One
// answer for every layer would hide that.
//
// The default engine is asked about itself and NOT about a broker, because it
// holds its own accounts — a fresh client has no broker layer at all, and
// demanding a hosting answer for one would re-introduce the substrate this
// default removes. An engine that has no credential store (dagnats, windmill)
// keeps the broker question, since its recipes call SaaS APIs through one.
func deploymentError(fields map[string]string, engine string, usesNango bool) string {
	if engine == "executor" {
		if msg := hostingChoice("executor", fields["executor"]); msg != "" {
			return msg
		}
	}
	if engine == "windmill" {
		if msg := hostingChoice("windmill", fields["windmill"]); msg != "" {
			return msg
		}
	}
	if usesNango {
		if msg := hostingChoice("nango", fields["nango"]); msg != "" {
			return msg
		}
	}
	return ""
}

// clientUsesNango reports whether anything under the client references the
// broker: recipes, flows or env examples. A client that never touches Nango is
// not asked to declare where Nango runs.
// clientUsesNango reports whether a client actually reaches for a broker, so the
// test can ask for `deployment.nango` only when one is in use.
//
// It must read USAGE, not mentions. A comment saying "a broker is opt-in" — or a
// fieldbook explaining that Nango exists — made every scaffolded client look like
// it needed a broker, so `new-client.sh` produced a client that failed the
// contract test on its first run. Prose about a layer is not a dependency on it.
func clientUsesNango(dir string) bool {
	found := false
	_ = filepath.Walk(dir, func(path string, info os.FileInfo, err error) error {
		if err != nil || found || info.IsDir() {
			return nil
		}
		switch filepath.Ext(path) {
		case ".json", ".yaml", ".yml", ".go", ".ts":
		default:
			return nil
		}
		raw, err := os.ReadFile(path)
		if err != nil {
			return nil
		}
		for line := range strings.SplitSeq(string(raw), "\n") {
			text := strings.ToLower(strings.TrimSpace(line))
			// Skip comments in every flavour the repo writes them in.
			if text == "" || strings.HasPrefix(text, "#") ||
				strings.HasPrefix(text, "//") || strings.HasPrefix(text, "*") ||
				strings.HasPrefix(text, "/*") {
				continue
			}
			// A real use names the broker as a dependency: a proxy URL, the
			// header it requires, the env var, or the connections file.
			if strings.Contains(text, "provider-config-key") ||
				strings.Contains(text, "nango_host") ||
				strings.Contains(text, "nango_secret_key") ||
				strings.Contains(text, "nango_client_id") ||
				strings.Contains(text, "nango-connect") ||
				strings.Contains(text, "/proxy/") ||
				strings.Contains(text, "connections.json") {
				found = true
				return nil
			}
		}
		return nil
	})
	return found
}

// TestClientFieldbooks enforces the fieldbook-per-client structure: every
// client folder (except the template dirs) must have a README.md copied from
// the FIELDBOOK template. Covers both layouts: clients/<client>/README.md and
// the legacy workflows/<client>/README.md.
func TestClientFieldbooks(t *testing.T) {
	found := 0
	// Hint points at the template checkout when validating an ops repo.
	templateHint := "clients/_template/FIELDBOOK.md"
	if os.Getenv("WORKFLOWS_DIR") != "" {
		if tc := os.Getenv("TURVEZ_CHECKOUT"); tc != "" {
			templateHint = tc + "/clients/_template/FIELDBOOK.md"
		} else {
			templateHint = "<turvez-template>/clients/_template/FIELDBOOK.md (set TURVEZ_CHECKOUT)"
		}
	}
	for _, d := range clientFolders(t) {
		found++
		readme := filepath.Join(d, "README.md")
		raw, err := os.ReadFile(readme)
		if err != nil {
			t.Errorf("%s: missing README.md (copy %s)", d, templateHint)
			continue
		}
		if !strings.Contains(string(raw), "Fieldbook:") {
			t.Errorf("%s/README.md: must start from the FIELDBOOK template (missing 'Fieldbook:' header)", d)
		}
	}
	if found == 0 {
		t.Fatal("no client folders found")
	}
}

// TestNoRealClientsInTemplate keeps this public repo template-only.
// Real customers live in a private turvez-ops checkout (see docs/ops-repo.md).
// Allowlist: _templates/_template, example-client, ops, personal. Anything
// else fails with a move-to-ops message. Skipped when WORKFLOWS_DIR points at
// an ops repo (there, any client folder is legitimate). Covers both layouts.
func TestNoRealClientsInTemplate(t *testing.T) {
	if os.Getenv("WORKFLOWS_DIR") != "" {
		t.Skip("ops repo under test: any client folder is allowed")
	}
	allowed := map[string]bool{
		"_templates": true, "_template": true,
		// One worked example per engine kind: `executor-example` is the default
		// engine, `example-client` the exception path. Both are fixtures the
		// tests read, not customers.
		"executor-example": true,
		"example-client":   true, "ops": true, "personal": true,
	}
	for _, d := range clientFolders(t) {
		base := filepath.Base(d)
		if !allowed[base] {
			t.Errorf("real client %q in template repo — move to turvez-ops (docs/ops-repo.md); template keeps only _templates/_template/executor-example/example-client/ops/personal", base)
		}
	}
}

// TestRecipeExpressionsCompile guarantees every transform.json expression
// embedded in ANY recipe at least parses+compiles. Sample-based eval tests
// (TestRecipeExpressions) only cover curated recipes; this catches the
// common LLM failure mode — a syntactically broken jq expression in a new
// client recipe — without needing per-recipe fixtures.
func TestRecipeExpressionsCompile(t *testing.T) {
	checked := 0
	for path, wf := range loadRecipes(t) {
		for _, s := range wf.Steps {
			expr := s.Metadata["expression"]
			if s.Task != "transform.json" || expr == "" {
				continue
			}
			checked++
			if err := handlers.CompileExpression(expr); err != nil {
				t.Errorf("%s step %q: %v", path, s.ID, err)
			}
		}
		t.Logf("%s: expressions compile", path)
	}
	if checked == 0 {
		// Same rule as recipeRefs: a checkout with no dagnats recipes has
		// nothing to compile, and that is valid on a Windmill-only repo.
		if !hasDagnatsClient(t) {
			t.Skip("no dagnats recipes in this checkout")
		}
		t.Fatal("no transform.json expressions found — check the glob")
	}
}

func depExistsLater(steps []stepDef, id string) bool {
	for _, s := range steps {
		if s.ID == id {
			return true
		}
	}
	return false
}

func checkAcyclic(steps []stepDef) error {
	indeg := map[string]int{}
	next := map[string][]string{}
	for _, s := range steps {
		indeg[s.ID] += 0
		for _, d := range s.DependsOn {
			indeg[s.ID]++
			next[d] = append(next[d], s.ID)
		}
	}
	var queue []string
	for id, n := range indeg {
		if n == 0 {
			queue = append(queue, id)
		}
	}
	seen := 0
	for len(queue) > 0 {
		id := queue[0]
		queue = queue[1:]
		seen++
		for _, m := range next[id] {
			indeg[m]--
			if indeg[m] == 0 {
				queue = append(queue, m)
			}
		}
	}
	if seen != len(steps) {
		return errCycle("dependency graph has a cycle")
	}
	return nil
}

type cycleErr string

func errCycle(s string) error    { return cycleErr(s) }
func (e cycleErr) Error() string { return string(e) }

// isThree tolerates gojq returning int for length.
func isThree(v any) bool {
	switch n := v.(type) {
	case int:
		return n == 3
	case float64:
		return n == 3
	}
	return false
}

// eval runs a recipe's jq expression against sample data.
func eval(t *testing.T, expr string, input any) any {
	t.Helper()
	raw, err := json.Marshal(input)
	if err != nil {
		t.Fatalf("marshal sample: %v", err)
	}
	var normalized any
	if err := json.Unmarshal(raw, &normalized); err != nil {
		t.Fatalf("normalize sample: %v", err)
	}
	res, err := handlers.ApplyJQLight(normalized, expr)
	if err != nil {
		t.Fatalf("expr %q: %v", expr, err)
	}
	return res
}

func exprOf(wf workflowFile, stepID string) string {
	for _, s := range wf.Steps {
		if s.ID == stepID {
			return s.Metadata["expression"]
		}
	}
	return ""
}

// hasOnFailureFor reports whether step stepID declares an on_failure target.
func hasOnFailureFor(wf workflowFile, stepID string) bool {
	for _, s := range wf.Steps {
		if s.ID == stepID {
			return s.OnFailure != ""
		}
	}
	return false
}

func TestRecipeExpressions(t *testing.T) {
	all := loadRecipes(t)
	require := func(tt *testing.T, key string) workflowFile {
		tt.Helper()
		wf, ok := all[key]
		if !ok {
			// Curated fixtures live only in the template. When WORKFLOWS_DIR
			// points at a private ops repo, that recipe legitimately absents.
			tt.Skipf("fixture %q absent (ops repo under test?)", key)
		}
		return wf
	}

	t.Run("hubspot-lead-to-slack", func(t *testing.T) {
		wf := require(t, "example-client/hubspot-lead-to-slack.json")
		// Manual run input and trigger-envelope input must both work.
		for _, runInput := range []any{
			map[string]any{"lead_id": "123"},
			map[string]any{"trigger": "webhook", "data": map[string]any{"lead_id": "123"}},
		} {
			fetch := eval(t, exprOf(wf, "build-fetch"), runInput)
			m := fetch.(map[string]any)
			if m["method"] != "GET" || !strings.Contains(m["url"].(string), "123") {
				t.Fatalf("fetch payload: %#v", m)
			}
		}
		notify := eval(t, exprOf(wf, "build-notify"), map[string]any{
			"status": 200, "json": map[string]any{"properties": map[string]any{
				"firstname": "Ada", "lastname": "L", "email": "a@x.io",
			}},
		})
		nm := notify.(map[string]any)
		if !strings.Contains(nm["message"].(string), "Ada") {
			t.Fatalf("notify payload: %#v", nm)
		}
	})

	t.Run("invoice-paid-route", func(t *testing.T) {
		wf := require(t, "example-client/invoice-paid-route.json")
		hi := eval(t, exprOf(wf, "shape"), map[string]any{
			"json": map[string]any{"total": 20000.0, "customer": "Acme"},
		}).(map[string]any)
		if hi["high_value"] != true {
			t.Fatalf("high_value: %#v", hi)
		}
		lo := eval(t, exprOf(wf, "shape"), map[string]any{
			"json": map[string]any{"total": 50.0, "customer": "Acme"},
		}).(map[string]any)
		if lo["high_value"] != false {
			t.Fatalf("high_value: %#v", lo)
		}
		vip := eval(t, exprOf(wf, "shape-vip"), hi).(map[string]any)
		if !strings.Contains(vip["message"].(string), "VIP") {
			t.Fatalf("vip message: %#v", vip)
		}
		// skip_if parity: engine skips shape-vip when high_value == false.
		matched, err := handlers.Compare(lo["high_value"], "==", false)
		if err != nil || !matched {
			t.Fatalf("skip_if parity: %v %v", matched, err)
		}
	})

	t.Run("nightly-sync", func(t *testing.T) {
		wf := require(t, "example-client/nightly-sync.json")
		fetch := eval(t, exprOf(wf, "build-fetch"), nil)
		if fetch.(map[string]any)["method"] != "GET" {
			t.Fatalf("fetch payload: %#v", fetch)
		}
		sum := eval(t, exprOf(wf, "summarize"), map[string]any{
			"json": map[string]any{"results": []any{1.0, 2.0, 3.0}},
		}).(map[string]any)
		if !isThree(sum["count"]) {
			t.Fatalf("count: %#v", sum)
		}
		push := eval(t, exprOf(wf, "build-push"), sum).(map[string]any)
		if push["method"] != "POST" {
			t.Fatalf("push payload: %#v", push)
		}
	})

	t.Run("approval-refund", func(t *testing.T) {
		wf := require(t, "example-client/approval-refund.json")
		review := eval(t, exprOf(wf, "build-review"), map[string]any{
			"order_id": "ord_1", "amount": 42.5, "reason": "dup",
		}).(map[string]any)
		if review["order_id"] != "ord_1" {
			t.Fatalf("review: %#v", review)
		}
		fanIn := map[string]any{
			"approve":      map[string]any{"by": "ops"},
			"build-review": review,
		}
		refund := eval(t, exprOf(wf, "build-refund"), fanIn).(map[string]any)
		if refund["method"] != "POST" {
			t.Fatalf("refund payload: %#v", refund)
		}
	})

	t.Run("ops-dlq-watchdog", func(t *testing.T) {
		wf := require(t, "ops/dlq-watchdog.json")
		alert := eval(t, exprOf(wf, "build-alert"), map[string]any{
			"stream": "DEAD_LETTERS", "depth": 3.0, "threshold": 0, "alert": true,
		}).(map[string]any)
		if alert["webhook_secret"] != "OPS_SLACK_WEBHOOK_URL" {
			t.Fatalf("alert payload: %#v", alert)
		}
		text := alert["payload"].(map[string]any)["text"].(string)
		for _, want := range []string{"3", "DEAD_LETTERS", "dagnats dlq list", "dagnats dlq replay"} {
			if !strings.Contains(text, want) {
				t.Fatalf("alert text %q does not tell the operator how to act (%q)", text, want)
			}
		}
		// The watchdog is the layer that covers silent failures, so its own
		// failure must be loud: a dead check step pages instead of dying quiet.
		if !strings.Contains(text, "repeats") {
			t.Fatalf("alert text should say the alert repeats until the DLQ drains: %q", text)
		}
		if !hasOnFailureFor(wf, "check") {
			t.Fatal("check step must set on_failure so a broken watchdog pages")
		}
		// skip_if parity: empty DLQ skips the alert step.
		matched, err := handlers.Compare(false, "==", false)
		if err != nil || !matched {
			t.Fatalf("skip_if parity: %v %v", matched, err)
		}
	})
}

// TestClientManifests enforces the manifest rules from docs/client-spine.md:
//
//   - every client folder has a client.yaml;
//   - `client:` matches the folder name;
//   - `engine:` is a known engine;
//   - the engine's source directory exists, and no OTHER engine directory is
//     active (one engine per client).
//
// This is the rule the docs claimed CI enforced while nothing read the file.
// A client with no engine directory at all is allowed while it is being
// drafted (scaffolding creates it, but a hand-made folder should not fail the
// build before its first recipe), yet two directories is always an error
// because it means the manifest and the tree disagree.
//
// Legacy phase-1 checkouts are exempt: a flat workflows/<client>/*.json folder
// with no automation/ tree predates client.yaml, and the whole point of
// accepting that layout is that an ops repo finishes its migration on its own
// schedule. Demanding the manifest there would make the migration mandatory on
// the next push, which is exactly what the layout rule promises not to do.
func TestClientManifests(t *testing.T) {
	knownEngines := loadEngines(t)
	knowledgeCfg := loadKnowledgeConfig(t)

	for _, dir := range clientFolders(t) {
		name := filepath.Base(dir)
		manifest := filepath.Join(dir, "client.yaml")
		raw, err := os.ReadFile(manifest)
		if err != nil {
			// Phase-1 folder: flat recipes, no automation/ tree, no manifest.
			// The exemption must not leak into a folder that already has an
			// automation/ tree — that one is phase-3 shaped and owes a manifest.
			if legacyFlatLayout(dir) && !hasAutomationTree(dir) {
				t.Logf("%s: phase-1 checkpoint (no client.yaml yet); manifests become required once automation/<engine>/ exists", dir)
				continue
			}
			t.Errorf("%s: missing client.yaml (copy clients/_template/client.yaml)", dir)
			continue
		}

		fields := parseManifest(raw)
		if got := fields["client"]; got != name {
			t.Errorf("%s: client: %q does not match the folder name %q", manifest, got, name)
		}

		runtime := fields["runtime"]
		switch runtime {
		case "", "shared", "dedicated":
			// Empty is tolerated for phase-1 folders that predate the manifest
			// fields; anything else is a typo the isolation check depends on.
		default:
			t.Errorf("%s: runtime: %q must be shared or dedicated", manifest, runtime)
		}
		if runtime == "dedicated" && fields["host"] == "" {
			t.Errorf("%s: runtime: dedicated but no target.host — set the host this client runs on", manifest)
		}

		// Knowledge is a per-client capability slot, never an engine (docs/knowledge.md).
		// knowledge.json declares the provider names, default and requirements.
		if msg := knowledgeViolation(fields, fields["knowledge"], knowledgeCfg); msg != "" {
			t.Errorf("%s: %s", manifest, msg)
		}

		// Discovery mode is a declaration, not a behaviour switch: `single` is
		// the default and what every client did before the field existed. It
		// exists so a multi-stakeholder engagement says so in one place instead
		// of being inferred from whether a folder happens to exist — the folder
		// is the gate's trigger, this is the operator's intent.
		discovery := fields["discovery"]
		switch discovery {
		case "", "single":
		case "multi":
			// A multi-respondent engagement owes at least two interviews; the
			// failure mode is declaring it and never collecting, which leaves
			// the tree resting on one person's account.
			disc := filepath.Join(dir, "discovery")
			matches, _ := filepath.Glob(filepath.Join(disc, "*.processo.json"))
			if len(matches) < 2 {
				t.Errorf("%s: discovery: multi but %d processo.json in discovery/ (need >= 2, or set discovery: single)",
					manifest, len(matches))
			}
		default:
			t.Errorf("%s: discovery: %q must be single or multi", manifest, discovery)
		}

		engine := fields["engine"]
		if !knownEngines[engine] {
			t.Errorf("%s: engine: %q is not a known engine (%s) — add it to engines.json",
				manifest, engine, strings.Join(engineNames(knownEngines), "|"))
			continue
		}

		// The manifest records what the human operator said about where this
		// client runs; the repo does not infer a target. A Windmill client with
		// no base_url/workspace is an unconfirmed deployment — and the failure
		// mode is pushing one client's flow into another workspace.
		if engine == "windmill" {
			if err := windmillTargetError(fields); err != "" {
				t.Errorf("%s: %s", manifest, err)
			}
		}
		// Per-layer hosting: Windmill and Nango are answered separately, and a
		// client only declares the layer it actually uses.
		if msg := deploymentError(fields, engine, clientUsesNango(dir)); msg != "" {
			t.Errorf("%s: %s", manifest, msg)
		}

		// An engine that is not the default is a decision, and a decision with no
		// stated reason is indistinguishable from drift. The default needs none:
		// it is the absence of a reason. This is the only place the repo asks a
		// human "why this engine", so it costs one line per exception.
		// `ops/` is the platform namespace, not a client: its automations watch our
		// own runtime (e.g. the dagnats DLQ), so it is engine-bound by nature.
		if engine != defaultEngine(t) && fields["engine_reason"] == "" {
			switch filepath.Base(dir) {
			case "ops", "example-client", "executor-example":
			default:
				t.Errorf("%s: engine %q is not the default (%s) — add `engine_reason:` naming the contract clause (docs/client-spine.md#choosing-the-engine)",
					manifest, engine, defaultEngine(t))
			}
		}

		// Count active engine dirs; more than one means the manifest and the
		// tree disagree, which is the failure mode the docs promise to catch.
		var active []string
		for candidate := range knownEngines {
			if fi, err := os.Stat(filepath.Join(dir, "automation", candidate)); err == nil && fi.IsDir() {
				active = append(active, candidate)
			}
		}
		switch {
		case len(active) > 1:
			t.Errorf("%s: %d engine directories (%s) but a client runs exactly one engine",
				dir, len(active), strings.Join(active, ", "))
		case len(active) == 1 && active[0] != engine:
			t.Errorf("%s: client.yaml says engine: %s but automation/%s is the populated one",
				dir, engine, active[0])
		case len(active) == 1:
			// Manifest and tree agree — the healthy case.
		case legacyFlatLayout(dir):
			// Phase-1 migration state: recipes are still flat in the client
			// folder, so automation/ is absent by design until it migrates.
		default:
			// No engine source yet; the folder is a draft or an eval-only entry.
			// Not an error, but worth surfacing once so a stale folder is visible.
			t.Logf("%s: engine: %s declared, no automation/%s yet (draft or mid-migration)", dir, engine, engine)
		}
	}
}

// legacyFlatLayout reports whether dir still holds phase-1 flat recipes.
func legacyFlatLayout(dir string) bool {
	matches, err := filepath.Glob(filepath.Join(dir, "*.json"))
	return err == nil && len(matches) > 0
}

// hasAutomationTree reports whether dir has the phase-3 automation/ directory.
func hasAutomationTree(dir string) bool {
	fi, err := os.Stat(filepath.Join(dir, "automation"))
	return err == nil && fi.IsDir()
}

// enginesConfig is the subset of engines.json the contract needs. The file is
// the single source of truth for which engines exist; scripts/new-client.sh,
// scripts/validate.sh and scripts/verify-isolation.sh read the same file, so
// adding an engine is one edit instead of four.
type enginesConfig struct {
	Default          string                     `json:"default"`
	Engines          map[string]json.RawMessage `json:"engines"`
	CredentialLayers map[string]json.RawMessage `json:"credential_layers"`
}

// TestCredentialLayerIsNotAnEngine pins the distinction the catalogue exists to
// make: an engine executes a client's automation, a credential layer stores
// accounts for one. Conflating them is what made every client scaffold a broker
// it did not need, so the manifest has to carry `layer` explicitly rather than
// letting the set of names imply it.
func TestCredentialLayerIsNotAnEngine(t *testing.T) {
	raw, err := os.ReadFile("../engines.json")
	if err != nil {
		t.Skip("no engines.json in this checkout")
	}
	var cfg enginesConfig
	if err := json.Unmarshal(raw, &cfg); err != nil {
		t.Fatalf("engines.json: %v", err)
	}
	seen := map[string]bool{}
	for name, body := range cfg.Engines {
		var e struct {
			Layer string `json:"layer"`
		}
		if err := json.Unmarshal(body, &e); err != nil {
			t.Fatalf("engines[%s]: %v", name, err)
		}
		switch e.Layer {
		case "execution":
		case "auxiliary":
			// dagu: runs on the host, never a product surface, never a second
			// engine beside the client's own. Still execution, not credential.
		case "credential":
			t.Errorf("engines[%s] is declared as a credential layer inside `engines` — "+
				"a layer is not an engine (a client's engine is where automation runs); "+
				"declare it in `credential_layers` and keep the two decisions separate", name)
		case "":
			t.Errorf("engines[%s] has no `layer` — say whether it executes automation or stores credentials", name)
		default:
			t.Errorf("engines[%s] has unknown layer %q (want execution)", name, e.Layer)
		}
		seen[name] = true
	}
	// The default must be an execution engine: a client that lands on the
	// default lands somewhere its automation runs.
	if cfg.Default == "" {
		t.Fatal("engines.json declares no default")
	}
	if !seen[cfg.Default] {
		t.Fatalf("default %q is not a declared execution engine", cfg.Default)
	}
	for layer := range cfg.CredentialLayers {
		if layer == "comment" {
			continue // the manifest's own note, not a layer
		}
		if seen[layer] {
			t.Errorf("%q is both an engine and a credential layer", layer)
		}
		// The default engine holds its own accounts, so it must NOT be a
		// credential layer — that is why a fresh client needs no broker at all.
		if layer == cfg.Default {
			t.Errorf("the default engine %q is listed as a credential layer — it holds its own accounts", cfg.Default)
		}
	}
}

// loadEngines returns the set of known engine names. A missing or malformed
// engines.json falls back to the built-in set so a checkout pinned to an older
// release (which had no engines.json) still validates.
// defaultEngine reads the default from engines.json — the one place that states
// it. Hardcoding "executor" here would let engines.json and the tests drift, and
// this file exists to stop exactly that.
func defaultEngine(t *testing.T) string {
	t.Helper()
	raw, err := os.ReadFile("../engines.json")
	if err != nil {
		t.Fatalf("engines.json: %v", err)
	}
	var cfg enginesConfig
	if err := json.Unmarshal(raw, &cfg); err != nil {
		t.Fatalf("engines.json: %v", err)
	}
	return cfg.Default
}

func loadEngines(t *testing.T) map[string]bool {
	t.Helper()
	fallback := map[string]bool{"executor": true, "dagnats": true, "windmill": true, "dagu": true}
	raw, err := os.ReadFile("../engines.json")
	if err != nil {
		return fallback
	}
	var cfg enginesConfig
	if err := json.Unmarshal(raw, &cfg); err != nil {
		t.Errorf("engines.json: %v (falling back to %v)", err, fallback)
		return fallback
	}
	if len(cfg.Engines) == 0 {
		t.Error("engines.json: no engines defined")
		return fallback
	}
	if cfg.Default != "" {
		if _, ok := cfg.Engines[cfg.Default]; !ok {
			t.Errorf("engines.json: default %q is not a defined engine", cfg.Default)
		}
	}
	out := make(map[string]bool, len(cfg.Engines))
	for name := range cfg.Engines {
		out[name] = true
	}
	return out
}

// engineNames returns the engine names sorted, for stable error messages.
func engineNames(set map[string]bool) []string {
	return namesOf(set)
}

// namesOf returns a set's names sorted, for stable error messages.
func namesOf(set map[string]bool) []string {
	names := make([]string, 0, len(set))
	for n := range set {
		names = append(names, n)
	}
	sort.Strings(names)
	return names
}

// loadKnowledgeConfig reads knowledge.json: the machine-readable contract for
// the per-client `knowledge:` field (docs/knowledge.md). No silent fallback — a
// missing or malformed file, an unresolved path or a bad ref is a broken
// contract, not a default.
type knowledgeRequirement struct {
	Field   string              `json:"field"`
	Allowed []string            `json:"allowed"`
	When    map[string][]string `json:"when"`
}

type knowledgeTrigger struct {
	Flag     string `json:"flag"`
	Provider string `json:"provider"`
	Priority int    `json:"priority"`
	Reason   string `json:"reason"`
}

type knowledgeProvider struct {
	Summary  string                 `json:"summary"`
	Docs     []string               `json:"docs"`
	Skill    string                 `json:"skill"`
	Runbook  string                 `json:"runbook"`
	Requires []knowledgeRequirement `json:"requires"`
}

type knowledgeConfig struct {
	Default         string                       `json:"default"`
	ManifestField   string                       `json:"manifest_field"`
	Docs            string                       `json:"docs"`
	Picker          string                       `json:"picker"`
	NoTriggerReason string                       `json:"no_trigger_reason"`
	Providers       map[string]knowledgeProvider `json:"providers"`
	Triggers        map[string]knowledgeTrigger  `json:"triggers"`
}

func loadKnowledgeConfig(t *testing.T) knowledgeConfig {
	t.Helper()
	raw, err := os.ReadFile("../knowledge.json")
	if err != nil {
		t.Fatalf("knowledge.json: %v", err)
		return knowledgeConfig{}
	}
	var cfg knowledgeConfig
	if err := json.Unmarshal(raw, &cfg); err != nil {
		t.Fatalf("knowledge.json: %v", err)
		return knowledgeConfig{}
	}
	if len(cfg.Providers) == 0 {
		t.Fatal("knowledge.json: no providers defined")
	}
	if cfg.Default == "" {
		t.Fatal("knowledge.json: no default provider")
	}
	if _, ok := cfg.Providers[cfg.Default]; !ok {
		t.Errorf("knowledge.json: default %q is not a defined provider", cfg.Default)
	}
	if cfg.ManifestField == "" || cfg.Docs == "" || cfg.Picker == "" {
		t.Fatal("knowledge.json: manifest_field, docs and picker are required")
	}
	checkKnowledgeRef(t, cfg.Docs)
	checkKnowledgeRef(t, cfg.Picker)
	for name, p := range cfg.Providers {
		for _, ref := range append(append([]string{}, p.Docs...), p.Skill, p.Runbook) {
			if ref != "" {
				checkKnowledgeRef(t, ref)
			}
		}
		for _, req := range p.Requires {
			if req.Field == "" || len(req.Allowed) == 0 {
				t.Errorf("knowledge.json: provider %s has an incomplete requirement", name)
			}
			for k, vals := range req.When {
				if k == "" || len(vals) == 0 {
					t.Errorf("knowledge.json: provider %s has an incomplete when condition", name)
				}
			}
		}
	}
	for name, tr := range cfg.Triggers {
		if !strings.HasPrefix(tr.Flag, "--") {
			t.Errorf("knowledge.json: trigger %s has invalid flag %q", name, tr.Flag)
		}
		if _, ok := cfg.Providers[tr.Provider]; !ok {
			t.Errorf("knowledge.json: trigger %s points at unknown provider %q", name, tr.Provider)
		}
	}
	return cfg
}

func checkKnowledgeRef(t *testing.T, ref string) {
	t.Helper()
	path, anchor, _ := strings.Cut(ref, "#")
	full := filepath.Join("..", path)
	if _, err := os.Stat(full); err != nil {
		t.Errorf("knowledge.json: referenced path %q does not exist", path)
		return
	}
	if anchor == "" {
		return
	}
	raw, err := os.ReadFile(full)
	if err != nil {
		t.Errorf("knowledge.json: cannot read %q: %v", path, err)
		return
	}
	norm := func(s string) string {
		s = regexp.MustCompile(`[^a-z0-9]+`).ReplaceAllString(strings.ToLower(s), "-")
		return strings.Trim(s, "-")
	}
	for _, line := range strings.Split(string(raw), "\n") {
		if strings.HasPrefix(line, "## ") && norm(strings.TrimPrefix(line, "## ")) == anchor {
			return
		}
	}
	t.Errorf("knowledge.json: anchor #%s not found in %q", anchor, path)
}

// knowledgeViolation is the manifest gate for the knowledge slot; empty means valid.
func knowledgeViolation(fields map[string]string, knowledge string, cfg knowledgeConfig) string {
	if knowledge == "" {
		knowledge = cfg.Default
	}
	p, ok := cfg.Providers[knowledge]
	if !ok {
		names := make([]string, 0, len(cfg.Providers))
		for n := range cfg.Providers {
			names = append(names, n)
		}
		sort.Strings(names)
		return fmt.Sprintf("knowledge: %q is not a knowledge provider (knowledge.json: %s) — docs/knowledge.md",
			knowledge, strings.Join(names, "|"))
	}
	for _, req := range p.Requires {
		if !knowledgeWhenMatches(req.When, fields) || knowledgeAllowed(req.Allowed, fields[req.Field]) {
			continue
		}
		when := ""
		if len(req.When) > 0 {
			keys := make([]string, 0, len(req.When))
			for k := range req.When {
				keys = append(keys, k)
			}
			sort.Strings(keys)
			parts := make([]string, 0, len(keys))
			for _, k := range keys {
				parts = append(parts, fmt.Sprintf("%s in %s", k, strings.Join(req.When[k], "|")))
			}
			when = fmt.Sprintf(" (when %s)", strings.Join(parts, ", "))
		}
		return fmt.Sprintf("knowledge: %s requires %s in [%s]%s — docs/knowledge.md",
			knowledge, req.Field, strings.Join(req.Allowed, "|"), when)
	}
	return ""
}

func knowledgeWhenMatches(when map[string][]string, fields map[string]string) bool {
	for k, allowed := range when {
		if !knowledgeAllowed(allowed, fields[k]) {
			return false
		}
	}
	return true
}

func knowledgeAllowed(allowed []string, value string) bool {
	for _, a := range allowed {
		if value == a {
			return true
		}
	}
	return false
}

func TestKnowledgeGate(t *testing.T) {
	cfg := loadKnowledgeConfig(t)
	for _, tc := range []struct {
		name      string
		fields    map[string]string
		knowledge string
		wantErr   string
	}{
		{"missing uses default", map[string]string{"runtime": "shared"}, "", ""},
		{"none allowed", map[string]string{"runtime": "shared"}, "none", ""},
		{"retrieval on shared", map[string]string{"runtime": "shared"}, "retrieval", ""},
		{"foundry on dedicated", map[string]string{"runtime": "dedicated"}, "foundry", ""},
		{"foundry on shared", map[string]string{"runtime": "shared"}, "foundry", "requires runtime"},
		{"sensitive foundry no infra", map[string]string{"runtime": "dedicated", "data_class": "sensitive"}, "foundry", "requires infra"},
		{"sensitive foundry client infra", map[string]string{"runtime": "dedicated", "data_class": "sensitive", "infra": "client"}, "foundry", ""},
		{"sensitive foundry shared still fails", map[string]string{"runtime": "shared", "data_class": "sensitive", "infra": "client"}, "foundry", "requires runtime"},
		{"normal foundry no infra", map[string]string{"runtime": "dedicated", "data_class": "normal"}, "foundry", ""},
		{"unknown provider", map[string]string{"runtime": "shared"}, "graphrag", "is not a knowledge provider"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			got := knowledgeViolation(tc.fields, tc.knowledge, cfg)
			if tc.wantErr == "" {
				if got != "" {
					t.Fatalf("unexpected violation: %s", got)
				}
				return
			}
			if !strings.Contains(got, tc.wantErr) {
				t.Fatalf("violation %q does not contain %q", got, tc.wantErr)
			}
		})
	}
}

// parseManifest reads the tiny flat `key: value` subset of YAML that
// client.yaml uses. A full YAML parser would add a dependency for four keys;
// the template is a flat manifest by design (docs/client-spine.md). Values may
// carry a trailing comment, and a leading `#` line is ignored.
func parseManifest(raw []byte) map[string]string {
	out := map[string]string{}
	for _, line := range strings.Split(string(raw), "\n") {
		line = strings.TrimSpace(line)
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		key, value, ok := strings.Cut(line, ":")
		if !ok {
			continue
		}
		key = strings.TrimSpace(key)
		value = strings.TrimSpace(value)
		if i := strings.Index(value, "#"); i >= 0 {
			value = strings.TrimSpace(value[:i])
		}
		value = strings.Trim(value, `"'`)
		if key != "" {
			out[key] = value
		}
	}
	return out
}

// TestGenkitIsNotAnEngine pins docs/genkit.md. Genkit is an agent-loop
// capability: a flow in a Go service, in front of the client's engine. Adding
// it to engines.json would make new-client.sh scaffold an `automation/genkit/`
// tree and validate.sh claim a third orchestrator — the exact "one engine per
// client" violation the manifest test exists to prevent.
func TestGenkitIsNotAnEngine(t *testing.T) {
	if loadEngines(t)["genkit"] {
		t.Fatal("engines.json lists genkit: it is a capability (docs/genkit.md), not an engine — one engine per client")
	}
}
