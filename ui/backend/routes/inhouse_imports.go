package routes

// inhouse_imports.go (runshore-inhouse-import): INHOUSE restores customer-supplied dumps into
// RunShore-owned databases. One job per database; several jobs share an application. Each job runs its
// engine's adapter (inhouse/import/<engine>/import.sh) through four stages -- validate, provision, load,
// verify -- one job at a time (guardrail G5). Files stay under runtime/inhouse/imports/<id>/ (never in git).
// The adapter's validate stage removes the dump's privileged statements; they are never run. When verify
// passes, the restored copy is added as an INHOUSE database (owner inhouse) for registration and monitoring.
// v2 (runshore-inhouse-import-v2): only the Inhouse workspace may use it; each job is pinned to its cluster;
// a capacity guard runs before provision and before Start; copies can be stopped and started, and stop by
// themselves after the ADMIN auto-stop time unless registered (inhouse_cluster.go).

import (
	"bufio"
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/gin-gonic/gin"
)

const inhouseImportDir = "runtime/inhouse/imports"

var inhouseImportStages = []string{"validate", "provision", "load", "verify"}

var inhouseImportEngines = map[string]bool{"mysql": true, "postgresql": true, "mongodb": true, "sybase": true}

var inhouseImportName = regexp.MustCompile(`^[a-z0-9][a-z0-9-]{1,30}$`)

var (
	inhouseImportMu     sync.Mutex // job files
	inhouseImportRunMu  sync.Mutex // one import at a time (G5)
	inhouseImportActive string     // the job running now ("" = none)
)

var inhouseImportStageTimeout = 45 * time.Minute

// inhouseImportScript is the engine's adapter (a variable so tests can use a fake one).
var inhouseImportScript = func(root, engine string) string {
	return filepath.Join(root, "inhouse", "import", engine, "import.sh")
}

type inhouseStage struct {
	Name   string            `json:"name"`
	Status string            `json:"status"` // waiting | running | ok | failed
	Checks []customerDBCheck `json:"checks,omitempty"`
}

type inhouseImport struct {
	ID          string         `json:"id"`
	Customer    string         `json:"customer"`
	Application string         `json:"application"`
	Name        string         `json:"name"`
	Engine      string         `json:"engine"`
	ServerID    string         `json:"serverId,omitempty"` // v3b: an import stored on an existing INHOUSE server
	Source      string         `json:"source"`
	Target      string         `json:"target"`
	File        string         `json:"file"`
	Size        int64          `json:"size"`
	Status      string         `json:"status"` // queued | running | done | failed
	Message     string         `json:"message,omitempty"`
	Created     string         `json:"created"`
	Updated     string         `json:"updated"`
	Stages      []inhouseStage `json:"stages"`
	Context     string         `json:"context,omitempty"` // the cluster this copy lives on (v2)
	Scope       string         `json:"scope,omitempty"`   // kubernetes | aws | azure | gcp
	State       string         `json:"state,omitempty"`   // running | stopped (a finished import's copy)
	Started     string         `json:"started,omitempty"` // when the copy last started (auto-stop counts from here)
}

// RegisterInhouseImports wires the INHOUSE import API.
func RegisterInhouseImports(r *gin.Engine) {
	g := r.Group("/api/v1/inhouse/imports")
	g.GET("", listInhouseImportsHandler)
	g.POST("", startInhouseImportHandler)
	g.GET("/:id", getInhouseImportHandler)
	g.DELETE("/:id", dropInhouseImportHandler)
	g.POST("/:id/stop", inhouseCopyHandler("stop"))
	g.POST("/:id/start", inhouseCopyHandler("start"))
	r.Group("/api/v1/inhouse/orphans").DELETE("/:database", dropInhouseOrphanHandler)
	RegisterInhouseServers(r) // runshore-inhouse-v3a: database servers
	startInhouseAutoStop()
}

// inhouseWorkspaceRefused: imports belong to the Inhouse workspace (a request naming no workspace -- scripts,
// installers -- keeps working, the same rule as workspace_scope.go).
func inhouseWorkspaceRefused(c *gin.Context) bool {
	ws := strings.ToLower(strings.TrimSpace(c.Query("workspace")))
	if ws == "" || ws == "inhouse" {
		return false
	}
	c.JSON(http.StatusForbidden, gin.H{"error": "Imports belong to the Inhouse workspace (this request came from " + ws + ")."})
	return true
}

func inhouseJobDir(root, id string) string { return filepath.Join(root, inhouseImportDir, id) }

func saveInhouseImport(root string, job *inhouseImport) error {
	inhouseImportMu.Lock()
	defer inhouseImportMu.Unlock()
	job.Updated = time.Now().Format("2006-01-02 15:04:05")
	data, err := json.MarshalIndent(job, "", "  ")
	if err != nil {
		return err
	}
	p := filepath.Join(inhouseJobDir(root, job.ID), "job.json")
	if err := os.WriteFile(p+".tmp", data, 0o600); err != nil {
		return err
	}
	return os.Rename(p+".tmp", p)
}

func loadInhouseImport(root, id string) (*inhouseImport, error) {
	inhouseImportMu.Lock()
	defer inhouseImportMu.Unlock()
	data, err := os.ReadFile(filepath.Join(inhouseJobDir(root, id), "job.json"))
	if err != nil {
		return nil, err
	}
	var job inhouseImport
	if err := json.Unmarshal(data, &job); err != nil {
		return nil, err
	}
	return &job, nil
}

func listInhouseImports(root string) []inhouseImport {
	entries, _ := os.ReadDir(filepath.Join(root, inhouseImportDir))
	out := []inhouseImport{}
	for _, e := range entries {
		if !e.IsDir() {
			continue
		}
		if job, err := loadInhouseImport(root, e.Name()); err == nil {
			out = append(out, *job)
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Created > out[j].Created })
	return out
}

// versionAtLeast: target >= source, compared number by number ("8.4" >= "8.0").
func versionAtLeast(target, source string) bool {
	a, b := strings.Split(target, "."), strings.Split(source, ".")
	for i := 0; i < len(a) || i < len(b); i++ {
		var x, y int
		if i < len(a) {
			x, _ = strconv.Atoi(a[i])
		}
		if i < len(b) {
			y, _ = strconv.Atoi(b[i])
		}
		if x != y {
			return x > y
		}
	}
	return true
}

func listInhouseImportsHandler(c *gin.Context) {
	if inhouseWorkspaceRefused(c) {
		return
	}
	root, err := customerDBRoot()
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "repository root not found"})
		return
	}
	jobs := listInhouseImports(root)
	inhouseImportMu.Lock()
	active := inhouseImportActive
	inhouseImportMu.Unlock()
	for i := range jobs {
		// a job left running by a stopped backend is not running any more
		if jobs[i].Status == "running" && jobs[i].ID != active {
			jobs[i].Status, jobs[i].Message = "failed", "Interrupted (RunShore was restarted). Drop it and import again."
			_ = saveInhouseImport(root, &jobs[i])
		}
		if jobs[i].Status == "done" && jobs[i].State == "" {
			jobs[i].State = "running" // finished before v2
		}
		// A shared database follows its server's live lifecycle; do not show a stale
		// per-database "running" flag after the server has been stopped or gone missing.
		if jobs[i].ServerID != "" {
			if server, err := loadInhouseServer(root, jobs[i].ServerID); err == nil {
				live, ok := inhouseLiveCopies(server.Context)
				jobs[i].State = inhouseServerLiveState(*server, server.Context, live, ok)
			} else {
				jobs[i].State = "missing"
			}
		}
	}
	c.JSON(http.StatusOK, gin.H{"imports": jobs})
}

func getInhouseImportHandler(c *gin.Context) {
	if inhouseWorkspaceRefused(c) {
		return
	}
	root, err := customerDBRoot()
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "repository root not found"})
		return
	}
	job, err := loadInhouseImport(root, filepath.Base(c.Param("id")))
	if err != nil {
		c.JSON(http.StatusNotFound, gin.H{"error": "No import " + c.Param("id") + "."})
		return
	}
	c.JSON(http.StatusOK, gin.H{"import": job, "log": inhouseLogTail(root, job.ID, 200)})
}

func inhouseLogTail(root, id string, n int) string {
	data, err := os.ReadFile(filepath.Join(inhouseJobDir(root, id), "import.log"))
	if err != nil {
		return ""
	}
	lines := strings.Split(strings.TrimRight(string(data), "\n"), "\n")
	if len(lines) > n {
		lines = lines[len(lines)-n:]
	}
	return strings.Join(lines, "\n")
}

func startInhouseImportHandler(c *gin.Context) {
	if inhouseWorkspaceRefused(c) {
		return
	}
	root, err := customerDBRoot()
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "repository root not found"})
		return
	}
	f := func(k string) string { return strings.ToLower(strings.TrimSpace(c.PostForm(k))) }
	job := inhouseImport{Customer: f("customer"), Application: f("application"), Name: f("name"), Engine: f("engine"), ServerID: strings.TrimSpace(c.PostForm("serverId")), Source: f("source"), Target: f("target")}
	switch {
	case !inhouseImportName.MatchString(job.Customer):
		c.JSON(http.StatusBadRequest, gin.H{"error": "Customer: 2-31 characters, lower case letters, digits and dashes."})
		return
	case !inhouseImportName.MatchString(job.Application):
		c.JSON(http.StatusBadRequest, gin.H{"error": "Application: 2-31 characters, lower case letters, digits and dashes."})
		return
	case !inhouseImportName.MatchString(job.Name):
		c.JSON(http.StatusBadRequest, gin.H{"error": "Database name: 2-31 characters, lower case letters, digits and dashes."})
		return
	case !inhouseImportEngines[job.Engine]:
		c.JSON(http.StatusBadRequest, gin.H{"error": "Engine must be mysql, postgresql, mongodb or sybase."})
		return
	case job.Source == "" || job.Target == "":
		c.JSON(http.StatusBadRequest, gin.H{"error": "Choose the source and target versions."})
		return
	case !versionAtLeast(job.Target, job.Source):
		c.JSON(http.StatusBadRequest, gin.H{"error": "Downgrade " + job.Source + " -> " + job.Target + " is not supported."})
		return
	}
	// G3: the name is unique across the registry and the imports
	customerDBMu.Lock()
	list, _ := loadCustomerDBs(root)
	customerDBMu.Unlock()
	for _, db := range list {
		if db.Name == job.Name {
			c.JSON(http.StatusConflict, gin.H{"error": "A database called " + job.Name + " already exists."})
			return
		}
	}
	for _, other := range listInhouseImports(root) {
		if other.Name == job.Name {
			c.JSON(http.StatusConflict, gin.H{"error": "An import called " + job.Name + " already exists. Drop it first."})
			return
		}
	}
	// v3b: MySQL dumps can target a previously-created shared server. Other engines retain
	// their existing dedicated-instance path until their adapters support shared databases.
	cfg := loadInhouseConfig(root)
	if job.ServerID != "" {
		if job.Engine != "mysql" {
			c.JSON(http.StatusBadRequest, gin.H{"error": "Shared-server restore is currently supported for MySQL only. Clear the server selection or use a MySQL server."})
			return
		}
		server, why := inhouseReadyServerForImport(root, &job)
		if why != "" {
			c.JSON(http.StatusConflict, gin.H{"error": why})
			return
		}
		job.Context, job.Scope = server.Context, server.Scope
	} else {
		job.Context = inhouseResolveContext(cfg)
		if job.Context == "" {
			c.JSON(http.StatusConflict, gin.H{"error": "No Inhouse cluster: deploy the local Kubernetes cluster, or set ADMIN: Inhouse cluster."})
			return
		}
		job.Scope = inhouseScopeOf(root, job.Context)
		if job.Engine == "sybase" && job.Scope != "kubernetes" {
			c.JSON(http.StatusBadRequest, gin.H{"error": "SAP ASE copies are local only (ASE is not offered on AWS, Azure or GCP). The Inhouse cluster is " + job.Context + " (" + job.Scope + ")."})
			return
		}
		if checks, ok := inhouseCapacity(cfg, job.Context, job.Engine, job.Name); !ok {
			c.JSON(http.StatusConflict, gin.H{"error": inhouseFirstFail(checks), "checks": checks})
			return
		}
	}
	file, hdr, err := c.Request.FormFile("file")
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "Choose the dump file."})
		return
	}
	defer file.Close()
	b := make([]byte, 4)
	_, _ = rand.Read(b)
	job.ID = time.Now().Format("20060102-150405") + "-" + hex.EncodeToString(b)
	dir := inhouseJobDir(root, job.ID)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	job.File = strings.Map(func(r rune) rune {
		if r == '/' || r == '\\' || r < 32 {
			return '_'
		}
		return r
	}, filepath.Base(hdr.Filename))
	out, err := os.OpenFile(filepath.Join(dir, "dump.upload"), os.O_CREATE|os.O_WRONLY|os.O_TRUNC, 0o600)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	job.Size, err = io.Copy(out, file)
	out.Close()
	if err != nil || job.Size == 0 {
		_ = os.RemoveAll(dir)
		c.JSON(http.StatusBadRequest, gin.H{"error": "The dump file could not be stored (empty or interrupted)."})
		return
	}
	job.Status, job.Created = "queued", time.Now().Format("2006-01-02 15:04:05")
	for _, s := range inhouseImportStages {
		job.Stages = append(job.Stages, inhouseStage{Name: s, Status: "waiting"})
	}
	if err := saveInhouseImport(root, &job); err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	go runInhouseImport(root, job.ID)
	c.JSON(http.StatusAccepted, gin.H{"message": "Import " + job.Name + " queued.", "import": job})
}

func inhouseStageEnv(root string, job *inhouseImport) []string {
	kctx := inhouseJobContext(root, job) // fills Scope for jobs made before v2; read before job.Scope
	env := append(os.Environ(),
		"R="+root,
		"IMP_ID="+job.ID, "IMP_CUSTOMER="+job.Customer, "IMP_APP="+job.Application, "IMP_NAME="+job.Name,
		"IMP_ENGINE="+job.Engine, "IMP_SOURCE="+job.Source, "IMP_TARGET="+job.Target,
		"IMP_DIR="+inhouseJobDir(root, job.ID), "IMP_DUMP="+filepath.Join(inhouseJobDir(root, job.ID), "dump.upload"),
		"IMP_KUBE_CONTEXT="+kctx, "IMP_SCOPE="+job.Scope,
		"IMP_SERVER_ID="+job.ServerID,
		"IMP_MEM_REQUEST="+inhouseEngineMemory[job.Engine].Request, "IMP_MEM_LIMIT="+inhouseEngineMemory[job.Engine].Limit,
		"INHOUSE_NAMESPACE="+inhouseNamespace,
	)
	if job.ServerID != "" {
		// The resource names are deterministic. Keep Drop able to remove a failed job's
		// per-database Secret even if its server record was removed out of band. When
		// the record exists, use its canonical Resource after the API has validated it.
		resource := "inh-" + job.ServerID
		if server, err := loadInhouseServer(root, job.ServerID); err == nil && server.Resource != "" {
			resource = server.Resource
		}
		env = append(env, "IMP_SERVER_RES="+resource, "IMP_SERVER_SECRET="+resource+"-creds")
	}
	return env
}

func runInhouseStage(root string, job *inhouseImport, stage string) ([]customerDBCheck, string, string) {
	script := inhouseImportScript(root, job.Engine)
	if _, err := os.Stat(script); err != nil {
		return []customerDBCheck{{Status: "FAIL", Text: "adapter not found: " + script}}, "FAIL", ""
	}
	ctx, cancel := context.WithTimeout(context.Background(), inhouseImportStageTimeout)
	defer cancel()
	cmd := exec.CommandContext(ctx, "bash", script, stage)
	cmd.Dir = root
	cmd.Env = inhouseStageEnv(root, job)
	cmd.WaitDelay = time.Second
	out, _ := cmd.CombinedOutput()
	if ctx.Err() == context.DeadlineExceeded {
		return []customerDBCheck{{Status: "FAIL", Text: fmt.Sprintf("no answer within %s", inhouseImportStageTimeout)}}, "FAIL", string(out)
	}
	checks, result, _ := parseCustomerDBOutput(string(out))
	return checks, result, string(out)
}

func appendInhouseLog(root, id, stage, out string) {
	f, err := os.OpenFile(filepath.Join(inhouseJobDir(root, id), "import.log"), os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o600)
	if err != nil {
		return
	}
	defer f.Close()
	fmt.Fprintf(f, "=== %s %s ===\n%s\n", time.Now().Format("15:04:05"), stage, strings.TrimRight(out, "\n"))
}

// runInhouseImport runs the stages of one job; at the end the copy becomes an INHOUSE database.
func runInhouseImport(root, id string) {
	inhouseImportRunMu.Lock()
	defer inhouseImportRunMu.Unlock()
	inhouseImportMu.Lock()
	inhouseImportActive = id
	inhouseImportMu.Unlock()
	defer func() {
		inhouseImportMu.Lock()
		inhouseImportActive = ""
		inhouseImportMu.Unlock()
	}()
	job, err := loadInhouseImport(root, id)
	if err != nil {
		return
	}
	job.Status = "running"
	_ = saveInhouseImport(root, job)
	verifyOut := ""
	for i := range job.Stages {
		job.Stages[i].Status = "running"
		_ = saveInhouseImport(root, job)
		var pre []customerDBCheck
		if job.Stages[i].Name == "provision" {
			if job.ServerID != "" {
				if _, why := inhouseReadyServerForImport(root, job); why != "" {
					pre = []customerDBCheck{{Status: "FAIL", Text: why}}
					job.Stages[i].Checks, job.Stages[i].Status, job.Status = pre, "failed", "failed"
					job.Message = "Not restored: " + why
					appendInhouseLog(root, id, "server-check", job.Message)
					_ = saveInhouseImport(root, job)
					return
				}
			} else {
				capChecks, ok := inhouseCapacity(loadInhouseConfig(root), inhouseJobContext(root, job), job.Engine, job.Name)
				if !ok {
					job.Stages[i].Checks, job.Stages[i].Status, job.Status = capChecks, "failed", "failed"
					job.Message = "Not provisioned: " + inhouseFirstFail(capChecks) + " Then drop this import and import again."
					appendInhouseLog(root, id, "capacity", job.Message)
					_ = saveInhouseImport(root, job)
					return
				}
				pre = capChecks
			}
		}
		checks, result, out := runInhouseStage(root, job, job.Stages[i].Name)
		appendInhouseLog(root, id, job.Stages[i].Name, out)
		checks = append(pre, checks...)
		job.Stages[i].Checks = checks
		if result != "OK" {
			job.Stages[i].Status, job.Status = "failed", "failed"
			job.Message = strings.Title(job.Stages[i].Name) + " failed. The copy was not added; fix the cause, drop this import and import again." //nolint:staticcheck
			_ = saveInhouseImport(root, job)
			return
		}
		job.Stages[i].Status = "ok"
		if job.Stages[i].Name == "verify" {
			verifyOut = out
		}
		_ = saveInhouseImport(root, job)
	}
	if msg := addInhouseDatabase(root, job, verifyOut); msg != "" {
		job.Status, job.Message = "failed", msg
	} else {
		job.Status, job.Message = "done", job.Name+" is an Inhouse database now: register it in Databases."
		job.State, job.Started = "running", time.Now().Format("2006-01-02 15:04:05")
		if cfg := loadInhouseConfig(root); cfg.AutoStopMin > 0 {
			job.Message += fmt.Sprintf(" Unless registered, it stops by itself after %d minutes (ADMIN: Inhouse auto-stop).", cfg.AutoStopMin)
		}
	}
	_ = saveInhouseImport(root, job)
}

// addInhouseDatabase reads verify's RECORD line and the monitoring password it left, stores the
// password as every database's is stored, and adds the record (owner inhouse).
func addInhouseDatabase(root string, job *inhouseImport, verifyOut string) string {
	rec := customerDB{Customer: job.Customer, Name: job.Name, Engine: job.Engine, Direction: "pull", Location: "another", Owner: OwnerInhouse, Environment: "test"}
	sc := bufio.NewScanner(strings.NewReader(verifyOut))
	for sc.Scan() {
		line := strings.TrimSpace(sc.Text())
		if !strings.HasPrefix(line, "RECORD ") {
			continue
		}
		for _, kv := range strings.Fields(strings.TrimPrefix(line, "RECORD ")) {
			k, v, _ := strings.Cut(kv, "=")
			switch k {
			case "host":
				rec.Host = v
			case "port":
				rec.Port, _ = strconv.Atoi(v)
			case "user":
				rec.User = v
			case "database":
				rec.Database = v
			}
		}
	}
	if rec.Host == "" || rec.Port == 0 || rec.User == "" {
		return "Verify passed but did not report the database's address and account (RECORD line)."
	}
	pf := filepath.Join(inhouseJobDir(root, job.ID), "monitor.pass")
	pw, err := os.ReadFile(pf)
	_ = os.Remove(pf)
	if err != nil || strings.TrimSpace(string(pw)) == "" {
		return "Verify passed but left no monitoring password."
	}
	if err := writeCustomerDBSecret(root, rec.Name, strings.TrimSpace(string(pw))); err != nil {
		return "Could not store the monitoring password: " + err.Error()
	}
	customerDBMu.Lock()
	defer customerDBMu.Unlock()
	list, err := loadCustomerDBs(root)
	if err != nil {
		return err.Error()
	}
	for _, db := range list {
		if db.Name == rec.Name {
			return "A database called " + rec.Name + " was added meanwhile; the copy was not added."
		}
	}
	rec.LastChecked, rec.LastResult = time.Now().Format("2006-01-02 15:04"), "OK"
	if err := saveCustomerDBs(root, append(list, rec)); err != nil {
		return err.Error()
	}
	return ""
}

// dropInhouseImportHandler removes an import: its instance (adapter "drop"), its INHOUSE record and
// its files. A copy still registered with a monitoring tool is refused (unregister it first).
func dropInhouseImportHandler(c *gin.Context) {
	if inhouseWorkspaceRefused(c) {
		return
	}
	root, err := customerDBRoot()
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "repository root not found"})
		return
	}
	id := filepath.Base(c.Param("id"))
	job, err := loadInhouseImport(root, id)
	if err != nil {
		c.JSON(http.StatusNotFound, gin.H{"error": "No import " + id + "."})
		return
	}
	inhouseImportMu.Lock()
	active := inhouseImportActive
	inhouseImportMu.Unlock()
	if active == id {
		c.JSON(http.StatusConflict, gin.H{"error": job.Name + " is importing now. Wait for it to finish."})
		return
	}
	customerDBMu.Lock()
	list, _ := loadCustomerDBs(root)
	customerDBMu.Unlock()
	for _, db := range list {
		if db.Name == job.Name && db.Owner == OwnerInhouse && registeredAnywhere(db) {
			c.JSON(http.StatusConflict, gin.H{"error": "Unregister " + job.Name + " from every observability tool first."})
			return
		}
	}
	if job.ServerID != "" {
		// A failed Validate/Provision may have created only the per-database Secret. It is safe
		// to remove that job without a running server when the adapter never created the schema.
		// Once the marker exists, require the verified live server before issuing DROP DATABASE.
		if _, statErr := os.Stat(filepath.Join(inhouseJobDir(root, id), "shared-db-created")); statErr == nil {
			if _, why := inhouseReadyServerForImport(root, job); why != "" {
				c.JSON(http.StatusConflict, gin.H{"error": "Start the shared database server before dropping this database: " + why})
				return
			}
		}
	}
	inhouseOpMu.Lock()
	checks, result, out := runInhouseStage(root, job, "drop")
	inhouseOpMu.Unlock()
	appendInhouseLog(root, id, "drop", out)
	if result != "OK" {
		c.JSON(http.StatusUnprocessableEntity, gin.H{"error": "Drop did not complete.", "checks": checks})
		return
	}
	customerDBMu.Lock()
	if latest, err := loadCustomerDBs(root); err == nil {
		kept := latest[:0]
		for _, db := range latest {
			if !(db.Name == job.Name && db.Owner == OwnerInhouse) {
				kept = append(kept, db)
			}
		}
		_ = saveCustomerDBs(root, kept)
	}
	customerDBMu.Unlock()
	_ = os.Remove(customerDBSecretPath(root, job.Name))
	_ = os.RemoveAll(inhouseJobDir(root, id))
	inhouseLiveReset()
	message := "Dropped " + job.Name + " (its instance, record and files)."
	if job.ServerID != "" {
		message = "Dropped " + job.Name + " from shared server " + job.ServerID + "; the server, its other databases and storage were preserved."
	}
	c.JSON(http.StatusOK, gin.H{"message": message, "checks": checks})
}

// inhouseCopyHandler: POST /:id/stop and /:id/start for a finished import's copy. A copy registered with an
// observability tool is not stopped (unregister it first, the same rule as Drop).
func inhouseCopyHandler(action string) gin.HandlerFunc {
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
		job, err := loadInhouseImport(root, id)
		if err != nil {
			c.JSON(http.StatusNotFound, gin.H{"error": "No import " + id + "."})
			return
		}
		if job.Status != "done" {
			c.JSON(http.StatusConflict, gin.H{"error": "Only a finished import has a copy to " + action + "."})
			return
		}
		if job.ServerID != "" {
			c.JSON(http.StatusConflict, gin.H{"error": "This database uses shared server " + job.ServerID + ". Manage Start and Stop under Database servers; the database import does not own the server."})
			return
		}
		if job.State == "" {
			job.State = "running"
		}
		if (action == "stop" && job.State == "stopped") || (action == "start" && job.State == "running") {
			c.JSON(http.StatusOK, gin.H{"message": job.Name + " is already " + job.State + ".", "import": job})
			return
		}
		if action == "stop" && inhouseRegistered(root, job.Name) {
			c.JSON(http.StatusConflict, gin.H{"error": "Unregister " + job.Name + " from every observability tool first: monitoring needs it running."})
			return
		}
		msg := "Stopped by hand; its data is kept. Start it again when needed."
		if action == "start" {
			msg = "Running again."
			if cfg := loadInhouseConfig(root); cfg.AutoStopMin > 0 {
				msg += fmt.Sprintf(" Unless registered, it stops by itself after %d minutes (ADMIN: Inhouse auto-stop).", cfg.AutoStopMin)
			}
		}
		checks, errMsg := changeInhouseCopy(root, job, action, msg)
		if errMsg != "" {
			c.JSON(http.StatusConflict, gin.H{"error": errMsg, "checks": checks})
			return
		}
		c.JSON(http.StatusOK, gin.H{"message": job.Message, "checks": checks, "import": job})
	}
}
