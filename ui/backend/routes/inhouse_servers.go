package routes

// inhouse_servers.go (runshore-inhouse-v3a): INHOUSE database servers. A customer's server is created
// first, at a chosen engine and version, sized from its Plan (expected data + headroom); dumps are then
// imported into it (v3b). One server per customer, engine and version. Records stay under
// runtime/inhouse/servers/<id>/ (never in git); the instance is made by inhouse/server/<engine>/server.sh
// (create | stop | start | drop) on the Inhouse cluster, which each server keeps for good (pinned).
//   GET    /api/v1/inhouse/servers             list, state read live
//   POST   /api/v1/inhouse/servers?plan=1      plan only: size, checks, advice; nothing created
//   POST   /api/v1/inhouse/servers             plan, then create when it fits (refused with the advice when not)
//   POST   /api/v1/inhouse/servers/:id/stop    scale to 0, data kept
//   POST   /api/v1/inhouse/servers/:id/start   capacity checked first
//   DELETE /api/v1/inhouse/servers/:id         instance, storage and Secret removed

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/gin-gonic/gin"
)

const inhouseServerDir = "runtime/inhouse/servers"

// inhouseServerVersions: what each engine offers (the same list as Import's target versions).
var inhouseServerVersions = map[string][]string{
	"mysql":      {"5.7", "8.0", "8.4"},
	"postgresql": {"13", "14", "15", "16", "17"},
	"mongodb":    {"6.0", "7.0", "8.0"},
	"sybase":     {"16.1"},
}

type inhouseDBServer struct {
	ID         string            `json:"id"`
	Customer   string            `json:"customer"`
	Engine     string            `json:"engine"`
	Version    string            `json:"version"`
	Resource   string            `json:"resource"`
	Context    string            `json:"context"`
	Scope      string            `json:"scope"`
	ExpectedMB int               `json:"expectedMB"`
	VolumeGiB  int               `json:"volumeGiB"`
	Memory     string            `json:"memory"`
	State      string            `json:"state"` // creating | running | starting | stopping | stopped | dropping | failed | missing
	Message    string            `json:"message,omitempty"`
	Advice     string            `json:"advice,omitempty"`
	Plan       []customerDBCheck `json:"plan,omitempty"`
	Checks     []customerDBCheck `json:"checks,omitempty"`
	Created    string            `json:"created"`
	Updated    string            `json:"updated"`
	Started    string            `json:"started,omitempty"`
}

var (
	inhouseServerMu   sync.Mutex // the record files
	inhouseServerOpMu sync.Mutex // one server operation at a time
)

var inhouseServerStageTimeout = 20 * time.Minute

// inhouseServerScript is the engine's server adapter (a variable so tests can use a fake one).
var inhouseServerScript = func(root, engine string) string {
	return filepath.Join(root, "inhouse", "server", engine, "server.sh")
}

func inhouseServerID(customer, engine, version string) string {
	return customer + "-" + engine + "-" + strings.ReplaceAll(version, ".", "-")
}

// RegisterInhouseServers wires the server API (called from RegisterInhouseImports).
func RegisterInhouseServers(r *gin.Engine) {
	g := r.Group("/api/v1/inhouse/servers")
	g.GET("", listInhouseServersHandler)
	g.POST("", createInhouseServerHandler)
	g.POST("/:id/stop", inhouseServerActionHandler("stop"))
	g.POST("/:id/start", inhouseServerActionHandler("start"))
	g.DELETE("/:id", inhouseServerActionHandler("drop"))
}

func inhouseServerPath(root, id string) string {
	return filepath.Join(root, inhouseServerDir, id, "server.json")
}

func saveInhouseServer(root string, s *inhouseDBServer) error {
	inhouseServerMu.Lock()
	defer inhouseServerMu.Unlock()
	s.Updated = time.Now().Format("2006-01-02 15:04:05")
	data, err := json.MarshalIndent(s, "", "  ")
	if err != nil {
		return err
	}
	p := inhouseServerPath(root, s.ID)
	if err := os.MkdirAll(filepath.Dir(p), 0o700); err != nil {
		return err
	}
	if err := os.WriteFile(p+".tmp", data, 0o600); err != nil {
		return err
	}
	return os.Rename(p+".tmp", p)
}

func loadInhouseServer(root, id string) (*inhouseDBServer, error) {
	inhouseServerMu.Lock()
	defer inhouseServerMu.Unlock()
	data, err := os.ReadFile(inhouseServerPath(root, id))
	if err != nil {
		return nil, err
	}
	var s inhouseDBServer
	if err := json.Unmarshal(data, &s); err != nil {
		return nil, err
	}
	return &s, nil
}

func listInhouseServers(root string) []inhouseDBServer {
	entries, _ := os.ReadDir(filepath.Join(root, inhouseServerDir))
	out := []inhouseDBServer{}
	for _, e := range entries {
		if s, err := loadInhouseServer(root, e.Name()); err == nil && e.IsDir() {
			out = append(out, *s)
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].ID < out[j].ID })
	return out
}

// inhouseReadyServerForImport validates the persisted server record against the live Kubernetes
// StatefulSet. A shared restore is allowed only on the exact running MySQL server selected by the UI.
func inhouseReadyServerForImport(root string, job *inhouseImport) (*inhouseDBServer, string) {
	if job == nil || job.ServerID == "" {
		return nil, "Choose an existing Inhouse database server."
	}
	if job.Engine != "mysql" {
		return nil, "Shared-server restore is currently supported for MySQL only."
	}
	wantID := inhouseServerID(job.Customer, job.Engine, job.Target)
	if job.ServerID != wantID {
		return nil, "The selected server does not match this customer, engine and target version."
	}
	s, err := loadInhouseServer(root, job.ServerID)
	if err != nil {
		return nil, "The selected Inhouse server record no longer exists. Refresh Database servers."
	}
	if s.Customer != job.Customer || s.Engine != job.Engine || s.Version != job.Target || s.Resource != "inh-"+s.ID || s.Context == "" {
		return nil, "The selected Inhouse server does not match the requested customer, engine, target version or resource identity."
	}
	if s.State != "running" {
		return nil, fmt.Sprintf("Inhouse server %s is %s; start it in Database servers first.", s.ID, s.State)
	}
	inhouseLiveReset()
	live, ok := inhouseLiveCopies(s.Context)
	if !ok {
		return nil, "Kubernetes on " + s.Context + " is not answering; the server cannot be verified."
	}
	l, found := live[s.ID]
	if !found || l.Kind != "server" {
		return nil, "The selected Inhouse server is not present as a server StatefulSet in Kubernetes."
	}
	if l.Customer != s.Customer || l.Engine != s.Engine || l.Replicas < 1 || l.Ready < l.Replicas {
		return nil, "The selected Inhouse server is not ready or its live customer/engine labels do not match its record."
	}
	return s, ""
}

// Server lifecycle belongs to Database servers. Imported database records must be removed first
// before a shared server can be dropped, and active/registered databases prevent stopping it.
func inhouseServerHasImportJobs(root, serverID string) bool {
	for _, job := range listInhouseImports(root) {
		if job.ServerID == serverID {
			return true
		}
	}
	return false
}

func inhouseServerHasActiveOrRegisteredImports(root, serverID string) bool {
	for _, job := range listInhouseImports(root) {
		if job.ServerID != serverID {
			continue
		}
		if job.Status == "queued" || job.Status == "running" || inhouseRegistered(root, job.Name) {
			return true
		}
	}
	return false
}

// inhouseServerLiveState: the state as the cluster shows it; a state in progress is kept as recorded.
func inhouseServerLiveState(s inhouseDBServer, kctx string, live map[string]inhouseLive, liveOK bool) string {
	switch s.State {
	case "creating", "starting", "stopping", "dropping", "failed":
		return s.State
	}
	if s.Context != kctx || !liveOK {
		return s.State // another cluster, or this one is not answering: as last recorded
	}
	l, found := live[s.ID]
	switch {
	case !found:
		return "missing"
	case l.Replicas == 0:
		return "stopped"
	case l.Ready < l.Replicas:
		return "starting"
	}
	return "running"
}

func listInhouseServersHandler(c *gin.Context) {
	if inhouseWorkspaceRefused(c) {
		return
	}
	root, err := customerDBRoot()
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "repository root not found"})
		return
	}
	servers := listInhouseServers(root)
	kctx := inhouseResolveContext(loadInhouseConfig(root))
	live, liveOK := inhouseLiveCopies(kctx)
	for i := range servers {
		servers[i].State = inhouseServerLiveState(servers[i], kctx, live, liveOK)
	}
	c.JSON(http.StatusOK, gin.H{"servers": servers, "cluster": kctx, "clusterAnswering": liveOK})
}

// inhouseServerResourcesRemain confirms whether a previous server still owns any Kubernetes
// object. A failed/unavailable API is an error (never interpreted as absence).
func inhouseServerResourcesRemain(s *inhouseDBServer) (bool, error) {
	if s == nil || s.Context == "" || s.ID == "" {
		return true, fmt.Errorf("server record has no pinned Kubernetes context or ID")
	}
	selector := "runshore.io/server=" + s.ID + ",runshore.io/owner=inhouse"
	checks := [][]string{
		{"get", "statefulset,service,pvc", "-n", inhouseNamespace, "-l", selector, "-o", "json", "--request-timeout=5s"},
		{"get", "secret", "-n", inhouseNamespace, "-l", "runshore.io/owner=inhouse,runshore.io/database=" + s.ID, "-o", "json", "--request-timeout=5s"},
	}
	for _, args := range checks {
		out, err := inhouseKubectl(s.Context, args...)
		if err != nil {
			return true, fmt.Errorf("could not verify old server resources: %w", err)
		}
		var list struct {
			Items []json.RawMessage `json:"items"`
		}
		if err := json.Unmarshal(out, &list); err != nil || list.Items == nil {
			if err == nil {
				err = fmt.Errorf("Kubernetes list has no items array")
			}
			return true, fmt.Errorf("could not read old server resources: %w", err)
		}
		if len(list.Items) > 0 {
			return true, nil
		}
	}
	return false, nil
}

func createInhouseServerHandler(c *gin.Context) {
	if inhouseWorkspaceRefused(c) {
		return
	}
	root, err := customerDBRoot()
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "repository root not found"})
		return
	}
	var in struct {
		Customer   string `json:"customer"`
		Engine     string `json:"engine"`
		Version    string `json:"version"`
		ExpectedMB int    `json:"expectedMB"`
	}
	if err := c.ShouldBindJSON(&in); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "The request could not be read."})
		return
	}
	in.Customer, in.Engine, in.Version = strings.ToLower(strings.TrimSpace(in.Customer)), strings.ToLower(strings.TrimSpace(in.Engine)), strings.TrimSpace(in.Version)
	offered := false
	for _, v := range inhouseServerVersions[in.Engine] {
		offered = offered || v == in.Version
	}
	switch {
	case !inhouseImportName.MatchString(in.Customer):
		c.JSON(http.StatusBadRequest, gin.H{"error": "Customer: 2-31 characters, lower case letters, digits and dashes."})
		return
	case inhouseServerVersions[in.Engine] == nil:
		c.JSON(http.StatusBadRequest, gin.H{"error": "Engine must be mysql, postgresql, mongodb or sybase."})
		return
	case !offered:
		c.JSON(http.StatusBadRequest, gin.H{"error": fmt.Sprintf("Version %s is not offered for %s (%s).", in.Version, in.Engine, strings.Join(inhouseServerVersions[in.Engine], ", "))})
		return
	case in.ExpectedMB < 1 || in.ExpectedMB > 10000000:
		c.JSON(http.StatusBadRequest, gin.H{"error": "Expected data size: a whole number of MB from 1 to 10000000 (the customer's database size, from the dump's manifest)."})
		return
	}
	cfg := loadInhouseConfig(root)
	kctx := inhouseResolveContext(cfg)
	if kctx == "" {
		c.JSON(http.StatusConflict, gin.H{"error": "No Inhouse cluster: deploy the local Kubernetes cluster, or set ADMIN: Inhouse cluster."})
		return
	}
	scope := inhouseScopeOf(root, kctx)
	if in.Engine == "sybase" && scope != "kubernetes" {
		c.JSON(http.StatusBadRequest, gin.H{"error": "SAP ASE servers are local only (ASE is not offered on AWS, Azure or GCP). The Inhouse cluster is " + kctx + " (" + scope + ")."})
		return
	}
	id := inhouseServerID(in.Customer, in.Engine, in.Version)
	if old, loadErr := loadInhouseServer(root, id); loadErr == nil {
		// Serialize reconciliation against an in-flight start/stop/drop. If the prior Drop removed
		// Kubernetes objects but crashed before deleting its record, this safely unlocks recreation.
		if !inhouseServerOpMu.TryLock() {
			c.JSON(http.StatusConflict, gin.H{"error": "Another INHOUSE server operation is still finishing. Refresh the server list and try again."})
			return
		}
		transitioning := old.State == "creating" || old.State == "starting" || old.State == "stopping" || old.State == "dropping"
		if transitioning {
			updated, parseErr := time.Parse("2006-01-02 15:04:05", old.Updated)
			if parseErr != nil || time.Since(updated) < 2*time.Minute {
				inhouseServerOpMu.Unlock()
				c.JSON(http.StatusConflict, gin.H{"error": fmt.Sprintf("%s is still recorded as %s. Wait for that operation to finish, then refresh.", id, old.State)})
				return
			}
		}
		if inhouseServerHasImportJobs(root, id) {
			inhouseServerOpMu.Unlock()
			c.JSON(http.StatusConflict, gin.H{"error": "This server still has imported database records. Remove those databases from INHOUSE > Import before recreating the server."})
			return
		}
		remain, verifyErr := inhouseServerResourcesRemain(old)
		if verifyErr != nil {
			inhouseServerOpMu.Unlock()
			c.JSON(http.StatusServiceUnavailable, gin.H{"error": "Cannot safely recreate this server because Kubernetes could not confirm that its old resources are gone: " + verifyErr.Error()})
			return
		}
		if remain {
			inhouseServerOpMu.Unlock()
			c.JSON(http.StatusConflict, gin.H{"error": "The old server still has Kubernetes resources (possibly a PVC terminating). Retry Drop and wait until it is removed before recreating it."})
			return
		}
		if err := os.RemoveAll(filepath.Dir(inhouseServerPath(root, id))); err != nil {
			inhouseServerOpMu.Unlock()
			c.JSON(http.StatusInternalServerError, gin.H{"error": "Kubernetes resources are gone, but the stale server record could not be cleared: " + err.Error()})
			return
		}
		inhouseLiveReset()
		inhouseServerOpMu.Unlock()
	} else if !os.IsNotExist(loadErr) {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "Could not read the previous INHOUSE server record: " + loadErr.Error()})
		return
	}
	plan := inhousePlanServer(cfg, kctx, scope, in.Engine, in.ExpectedMB, id)
	if c.Query("plan") == "1" {
		c.JSON(http.StatusOK, gin.H{"plan": plan, "id": id, "cluster": kctx, "scope": scope})
		return
	}
	if !plan.Fits {
		c.JSON(http.StatusConflict, gin.H{"error": plan.Advice, "checks": plan.Checks, "plan": plan})
		return
	}
	s := &inhouseDBServer{ID: id, Customer: in.Customer, Engine: in.Engine, Version: in.Version, Resource: "inh-" + id,
		Context: kctx, Scope: scope, ExpectedMB: in.ExpectedMB, VolumeGiB: plan.VolumeGiB, Memory: plan.Memory,
		State: "creating", Advice: plan.Advice, Plan: plan.Checks, Created: time.Now().Format("2006-01-02 15:04:05")}
	if err := saveInhouseServer(root, s); err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	go runInhouseServerAction(root, id, "create")
	c.JSON(http.StatusAccepted, gin.H{"message": "Creating " + id + " (" + plan.Advice + ")", "server": s})
}

// inhouseServerActionHandler: stop, start (capacity first) and drop. Each runs in the background; the list
// shows its progress (stopping, starting, dropping).
func inhouseServerActionHandler(action string) gin.HandlerFunc {
	return func(c *gin.Context) {
		if inhouseWorkspaceRefused(c) {
			return
		}
		root, err := customerDBRoot()
		if err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"error": "repository root not found"})
			return
		}
		id := filepath.Base(c.Param("id"))
		s, err := loadInhouseServer(root, id)
		if err != nil {
			c.JSON(http.StatusNotFound, gin.H{"error": "No server " + id + "."})
			return
		}
		switch s.State {
		case "creating", "starting", "stopping", "dropping":
			c.JSON(http.StatusConflict, gin.H{"error": id + " is " + s.State + " now. Wait for it to finish."})
			return
		}
		if action == "drop" && inhouseServerHasImportJobs(root, id) {
			c.JSON(http.StatusConflict, gin.H{"error": "Drop the imported databases attached to " + id + " first. This prevents deleting a server that still contains customer restores."})
			return
		}
		if action == "stop" && inhouseServerHasActiveOrRegisteredImports(root, id) {
			c.JSON(http.StatusConflict, gin.H{"error": "This server has an import in progress or a database registered for monitoring. Finish the import or unregister monitoring before stopping the shared server."})
			return
		}
		if action == "start" {
			cfg := loadInhouseConfig(root)
			if checks, ok := inhouseCapacity(cfg, s.Context, s.Engine, s.ID); !ok {
				c.JSON(http.StatusConflict, gin.H{"error": "Not started: " + inhouseFirstFail(checks), "checks": checks})
				return
			}
		}
		s.State = map[string]string{"stop": "stopping", "start": "starting", "drop": "dropping"}[action]
		s.Message = ""
		_ = saveInhouseServer(root, s)
		go runInhouseServerAction(root, id, action)
		c.JSON(http.StatusAccepted, gin.H{"message": strings.Title(s.State) + " " + id + ".", "server": s}) //nolint:staticcheck
	}
}

func inhouseServerEnv(root string, s *inhouseDBServer) []string {
	return append(os.Environ(),
		"R="+root, "SRV_ID="+s.ID, "SRV_CUSTOMER="+s.Customer, "SRV_ENGINE="+s.Engine, "SRV_VERSION="+s.Version,
		"SRV_RES="+s.Resource, "SRV_DIR="+filepath.Dir(inhouseServerPath(root, s.ID)),
		"SRV_KUBE_CONTEXT="+s.Context, "SRV_SCOPE="+s.Scope, fmt.Sprintf("SRV_VOLUME_GIB=%d", s.VolumeGiB),
		"SRV_MEM_REQUEST="+inhouseEngineMemory[s.Engine].Request, "SRV_MEM_LIMIT="+inhouseEngineMemory[s.Engine].Limit,
		"INHOUSE_NAMESPACE="+inhouseNamespace,
	)
}

func appendInhouseServerLog(root, id, stage, out string) {
	f, err := os.OpenFile(filepath.Join(filepath.Dir(inhouseServerPath(root, id)), "server.log"), os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o600)
	if err != nil {
		return
	}
	defer f.Close()
	fmt.Fprintf(f, "=== %s %s ===\n%s\n", time.Now().Format("15:04:05"), stage, strings.TrimRight(out, "\n"))
}

// runInhouseServerAction runs create | stop | start | drop through the engine's server adapter.
func runInhouseServerAction(root, id, action string) {
	inhouseServerOpMu.Lock()
	defer inhouseServerOpMu.Unlock()
	defer inhouseLiveReset()
	s, err := loadInhouseServer(root, id)
	if err != nil {
		return
	}
	script := inhouseServerScript(root, s.Engine)
	var checks []customerDBCheck
	result, out := "FAIL", ""
	if _, err := os.Stat(script); err != nil {
		checks = []customerDBCheck{{Status: "FAIL", Text: "server adapter not found: " + script}}
	} else {
		ctx, cancel := context.WithTimeout(context.Background(), inhouseServerStageTimeout)
		cmd := exec.CommandContext(ctx, "bash", script, action)
		cmd.Dir = root
		cmd.Env = inhouseServerEnv(root, s)
		cmd.WaitDelay = time.Second
		raw, _ := cmd.CombinedOutput()
		out = string(raw)
		if ctx.Err() == context.DeadlineExceeded {
			checks = []customerDBCheck{{Status: "FAIL", Text: fmt.Sprintf("no answer within %s", inhouseServerStageTimeout)}}
		} else {
			checks, result, _ = parseCustomerDBOutput(out)
		}
		cancel()
	}
	appendInhouseServerLog(root, id, action, out)
	s.Checks = checks
	if result != "OK" {
		s.State = "failed"
		s.Message = strings.Title(action) + " failed: " + strings.TrimSuffix(inhouseFirstFail(checks), ".") + ". Fix the cause, then drop it and create it again." //nolint:staticcheck
		if action == "drop" {
			s.Message = "Drop did not complete: " + inhouseFirstFail(checks)
		}
		_ = saveInhouseServer(root, s)
		return
	}
	now := time.Now().Format("2006-01-02 15:04:05")
	switch action {
	case "drop":
		_ = os.RemoveAll(filepath.Dir(inhouseServerPath(root, id)))
		return
	case "create", "start":
		s.State, s.Started = "running", now
		s.Message = "Running on " + s.Context + "."
		if cfg := loadInhouseConfig(root); cfg.AutoStopMin > 0 {
			s.Message += fmt.Sprintf(" Unless its databases are registered, it stops by itself after %d minutes (ADMIN: Inhouse auto-stop).", cfg.AutoStopMin)
		}
	case "stop":
		s.State, s.Message = "stopped", "Stopped; its data is kept. Start it again when needed."
	}
	_ = saveInhouseServer(root, s)
}

// inhouseServerAutoStop stops running servers older than the ADMIN auto-stop time (called by the auto-stop pass).
// v3b adds: a server holding a registered database keeps running.
func inhouseServerAutoStop(root string, cfg inhouseConfig, now time.Time) []string {
	var stopped []string
	for _, s := range listInhouseServers(root) {
		if s.State != "running" || inhouseServerHasActiveOrRegisteredImports(root, s.ID) {
			continue
		}
		t, err := time.ParseInLocation("2006-01-02 15:04:05", s.Started, time.Local)
		if err != nil || now.Sub(t) < time.Duration(cfg.AutoStopMin)*time.Minute {
			continue
		}
		srv := s
		srv.State = "stopping"
		_ = saveInhouseServer(root, &srv)
		runInhouseServerAction(root, s.ID, "stop")
		if after, err := loadInhouseServer(root, s.ID); err == nil && after.State == "stopped" {
			after.Message = fmt.Sprintf("Stopped automatically after %d minutes (ADMIN: Inhouse auto-stop); its data is kept. Start it again when needed.", cfg.AutoStopMin)
			_ = saveInhouseServer(root, after)
			stopped = append(stopped, s.ID)
		}
	}
	return stopped
}
