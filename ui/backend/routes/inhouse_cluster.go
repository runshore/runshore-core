package routes

// inhouse_cluster.go (runshore-inhouse-import-v2): where INHOUSE copies run and how many may run.
//   - ADMIN settings (same registry as every other setting; empty = default):
//     INHOUSE_KUBE_CONTEXT (default: the local Kubernetes context), INHOUSE_MAX_RUNNING (2),
//     INHOUSE_SPARE_GIB (2), INHOUSE_AUTOSTOP_MINUTES (120; 0 = never).
//   - Every import records its cluster (kube context) and scope; every adapter call and Drop use that
//     same context, whatever scope the UI shows later.
//   - Capacity guard: a copy starts only when fewer than INHOUSE_MAX_RUNNING copies run and the node keeps
//     INHOUSE_SPARE_GIB free after this copy's memory limit.
//   - Auto-stop: a copy not registered with any observability tool is scaled to 0 (data kept) after
//     INHOUSE_AUTOSTOP_MINUTES.
//   - SAP ASE copies are local only (ASE is not offered on AWS, Azure or GCP).

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/gin-gonic/gin"
)

const inhouseNamespace = "inhouse"

type inhouseConfig struct {
	Context     string // "" = the local Kubernetes context
	MaxRunning  int
	SpareBytes  int64
	AutoStopMin int
	HeadroomPct int // v3a: storage headroom the plan keeps (INHOUSE_HEADROOM_PERCENT)
}

// inhouseMemory: what each engine's copy requests and may use at most (one place: the adapters get it as env).
type inhouseMemory struct {
	Request, Limit string
	LimitBytes     int64
}

var inhouseEngineMemory = map[string]inhouseMemory{
	"mysql":      {"512Mi", "1Gi", 1 << 30},
	"postgresql": {"256Mi", "512Mi", 512 << 20},
	"mongodb":    {"512Mi", "1Gi", 1 << 30},
	"sybase":     {"1Gi", "2Gi", 2 << 30},
}

// inhouseLocalContexts: the same order the local Kubernetes scope uses (scope/manager.go).
var inhouseLocalContexts = []string{"k3d-db-platform", "minikube", "k3s", "docker-desktop"}

var inhouseOpMu sync.Mutex // stop, start, drop and auto-stop: one at a time

// inhouseKubectl runs kubectl against one context (a variable so tests never touch a real cluster).
var inhouseKubectl = func(kctx string, args ...string) ([]byte, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	full := append([]string{"--request-timeout=20s"}, args...)
	if kctx != "" {
		full = append([]string{"--context=" + kctx}, full...)
	}
	return exec.CommandContext(ctx, "kubectl", full...).Output()
}

func loadInhouseConfig(root string) inhouseConfig {
	cfg := inhouseConfig{MaxRunning: 2, SpareBytes: 2 << 30, AutoStopMin: 120, HeadroomPct: 30}
	vals, _ := readSecretsEnv(filepath.Join(root, "shared", "secrets", "runtime", "secrets.env"))
	num := func(key string, lo, hi int) (int, bool) {
		n, err := strconv.Atoi(strings.TrimSpace(vals[key]))
		return n, err == nil && n >= lo && n <= hi
	}
	if v := strings.TrimSpace(vals["INHOUSE_KUBE_CONTEXT"]); v != "" {
		cfg.Context = v
	}
	if n, ok := num("INHOUSE_MAX_RUNNING", 1, 10); ok {
		cfg.MaxRunning = n
	}
	if n, ok := num("INHOUSE_SPARE_GIB", 0, 32); ok {
		cfg.SpareBytes = int64(n) << 30
	}
	if n, ok := num("INHOUSE_AUTOSTOP_MINUTES", 0, 1440); ok {
		cfg.AutoStopMin = n
	}
	if n, ok := num("INHOUSE_HEADROOM_PERCENT", 0, 90); ok {
		cfg.HeadroomPct = n
	}
	return cfg
}

// inhouseResolveContext: the ADMIN setting, else the first local Kubernetes context that exists.
func inhouseResolveContext(cfg inhouseConfig) string {
	if cfg.Context != "" {
		return cfg.Context
	}
	out, err := inhouseKubectl("", "config", "get-contexts", "-o", "name")
	if err != nil {
		return ""
	}
	have := map[string]bool{}
	for _, name := range strings.Fields(string(out)) {
		have[name] = true
	}
	for _, c := range append([]string{os.Getenv("LOCAL_KUBERNETES_CONTEXT")}, inhouseLocalContexts...) {
		if c != "" && have[c] {
			return c
		}
	}
	return ""
}

// inhouseScopeOf: aws | azure | gcp when the context is a cloud cluster (shared/config/scopes.json,
// matched like every other reader: exact name, EKS ".../<name>", GKE "..._<name>"); else kubernetes.
func inhouseScopeOf(root, kctx string) string {
	data, err := os.ReadFile(filepath.Join(root, "shared", "config", "scopes.json"))
	if err != nil || kctx == "" {
		return "kubernetes"
	}
	var table map[string]json.RawMessage
	if json.Unmarshal(data, &table) != nil {
		return "kubernetes"
	}
	for _, p := range []string{"aws", "azure", "gcp"} {
		var e struct {
			KubeContext string `json:"kube_context"`
		}
		if json.Unmarshal(table[p], &e) != nil || e.KubeContext == "" {
			continue
		}
		if kctx == e.KubeContext || strings.HasSuffix(kctx, "/"+e.KubeContext) || strings.HasSuffix(kctx, "_"+e.KubeContext) {
			return p
		}
	}
	return "kubernetes"
}

// inhouseJobContext: the job's own cluster; jobs made before v2 get today's Inhouse cluster.
func inhouseJobContext(root string, job *inhouseImport) string {
	if job.Context == "" {
		job.Context = inhouseResolveContext(loadInhouseConfig(root))
		job.Scope = inhouseScopeOf(root, job.Context)
	}
	return job.Context
}

func inhouseGiB(b int64) float64 { return float64(b) / float64(1<<30) }

// inhouseNodeStats: the most memory and the most disk any node of the cluster reports available
// (kubelet stats summary: node.memory.availableBytes, node.fs.availableBytes).
func inhouseNodeStats(kctx string) (memFree, diskFree int64, err error) {
	out, err := inhouseKubectl(kctx, "get", "nodes", "-o", "jsonpath={.items[*].metadata.name}", "--request-timeout=5s")
	if err != nil {
		return 0, 0, fmt.Errorf("nodes not readable")
	}
	memFree, diskFree = -1, -1
	for _, n := range strings.Fields(string(out)) {
		raw, err := inhouseKubectl(kctx, "get", "--raw", "/api/v1/nodes/"+n+"/proxy/stats/summary", "--request-timeout=5s")
		if err != nil {
			continue
		}
		var s struct {
			Node struct {
				Memory struct {
					AvailableBytes *int64 `json:"availableBytes"`
				} `json:"memory"`
				Fs struct {
					AvailableBytes *int64 `json:"availableBytes"`
				} `json:"fs"`
			} `json:"node"`
		}
		if json.Unmarshal(raw, &s) != nil {
			continue
		}
		if s.Node.Memory.AvailableBytes != nil && *s.Node.Memory.AvailableBytes > memFree {
			memFree = *s.Node.Memory.AvailableBytes
		}
		if s.Node.Fs.AvailableBytes != nil && *s.Node.Fs.AvailableBytes > diskFree {
			diskFree = *s.Node.Fs.AvailableBytes
		}
	}
	if memFree < 0 {
		return 0, 0, fmt.Errorf("no node reported its memory")
	}
	return memFree, diskFree, nil
}

// inhouseNodeFree: the most memory any node of the cluster reports available.
func inhouseNodeFree(kctx string) (int64, error) {
	m, _, err := inhouseNodeStats(kctx)
	return m, err
}

// inhouseCapacity: may one more copy of this engine start on kctx? self (the database's own name) is
// not counted, so a copy that is starting again is not counted twice.
func inhouseCapacity(cfg inhouseConfig, kctx, engine, self string) ([]customerDBCheck, bool) {
	var checks []customerDBCheck
	ok := true
	add := func(status, format string, a ...any) {
		checks = append(checks, customerDBCheck{Status: status, Text: fmt.Sprintf(format, a...)})
		if status == "FAIL" {
			ok = false
		}
	}
	out, err := inhouseKubectl(kctx, "get", "statefulset", "-n", inhouseNamespace, "-l", "runshore.io/owner=inhouse", "-o", "json", "--request-timeout=5s")
	if err != nil {
		add("FAIL", "could not count the running Inhouse copies on %s (%v); refusing to assume that none are running", kctx, err)
	} else {
		var list struct {
			Items []struct {
				Metadata struct {
					Labels map[string]string `json:"labels"`
				} `json:"metadata"`
				Spec struct {
					Replicas *int `json:"replicas"`
				} `json:"spec"`
			} `json:"items"`
		}
		if decodeErr := json.Unmarshal(out, &list); decodeErr != nil {
			add("FAIL", "Kubernetes returned an unreadable Inhouse StatefulSet inventory on %s (%v); refusing to assume that none are running", kctx, decodeErr)
		} else if list.Items == nil {
			add("FAIL", "Kubernetes returned no Inhouse StatefulSet inventory on %s; refusing to assume that none are running", kctx)
		} else {
			running := 0
			for _, it := range list.Items {
				if it.Metadata.Labels["runshore.io/database"] == self {
					continue
				}
				if it.Spec.Replicas == nil || *it.Spec.Replicas > 0 {
					running++
				}
			}
			if running >= cfg.MaxRunning {
				add("FAIL", "%d Inhouse copies already run on %s (limit %d, ADMIN: Inhouse copies running at most). Stop or drop one first.", running, kctx, cfg.MaxRunning)
			} else {
				add("PASS", "%d of at most %d Inhouse copies run on %s", running, cfg.MaxRunning, kctx)
			}
		}
	}
	need := inhouseEngineMemory[engine].LimitBytes
	free, err := inhouseNodeFree(kctx)
	switch {
	case err != nil:
		add("FAIL", "free memory on %s could not be verified (%v); refusing to start a copy", kctx, err)
	case free-need < cfg.SpareBytes:
		add("FAIL", "not enough free memory on %s: %.1f GiB free, this copy may use up to %.1f GiB and %.1f GiB must stay spare (ADMIN: Inhouse memory kept spare)", kctx, inhouseGiB(free), inhouseGiB(need), inhouseGiB(cfg.SpareBytes))
	default:
		add("PASS", "memory on %s: %.1f GiB free, %.1f GiB after this copy (%.1f GiB kept spare)", kctx, inhouseGiB(free), inhouseGiB(free-need), inhouseGiB(cfg.SpareBytes))
	}
	return checks, ok
}

func inhouseFirstFail(checks []customerDBCheck) string {
	for _, c := range checks {
		if c.Status == "FAIL" {
			return c.Text
		}
	}
	return ""
}

func inhouseRegistered(root, name string) bool {
	customerDBMu.Lock()
	list, _ := loadCustomerDBs(root)
	customerDBMu.Unlock()
	for _, db := range list {
		if db.Name == name && db.Owner == OwnerInhouse && registeredAnywhere(db) {
			return true
		}
	}
	return false
}

// changeInhouseCopy stops (scale to 0, data kept) or starts (capacity guard first) a finished import's copy.
func changeInhouseCopy(root string, job *inhouseImport, action, message string) ([]customerDBCheck, string) {
	inhouseOpMu.Lock()
	defer inhouseOpMu.Unlock()
	kctx := inhouseJobContext(root, job)
	var pre []customerDBCheck
	if action == "start" {
		checks, ok := inhouseCapacity(loadInhouseConfig(root), kctx, job.Engine, job.Name)
		if !ok {
			return checks, "Not started: " + inhouseFirstFail(checks)
		}
		pre = checks
	}
	checks, result, out := runInhouseStage(root, job, action)
	appendInhouseLog(root, job.ID, action, out)
	checks = append(pre, checks...)
	if result != "OK" {
		return checks, map[string]string{"start": "Start", "stop": "Stop"}[action] + " did not complete."
	}
	if action == "start" {
		job.State, job.Started = "running", time.Now().Format("2006-01-02 15:04:05")
	} else {
		job.State = "stopped"
	}
	job.Message = message
	_ = saveInhouseImport(root, job)
	inhouseLiveReset()
	return checks, ""
}

var (
	inhouseAutoStopOnce  sync.Once
	inhouseAutoStopEvery = time.Minute
)

func startInhouseAutoStop() {
	inhouseAutoStopOnce.Do(func() {
		if inhouseAutoStopEvery <= 0 { // tests: no timer
			return
		}
		go func() {
			for range time.Tick(inhouseAutoStopEvery) {
				if root, err := customerDBRoot(); err == nil {
					inhouseAutoStopPass(root, time.Now())
				}
			}
		}()
	})
}

// inhouseAutoStopPass stops every running copy older than the ADMIN auto-stop time that is not registered
// with an observability tool (registered copies keep running: monitoring needs them; they still count
// towards INHOUSE_MAX_RUNNING).
func inhouseAutoStopPass(root string, now time.Time) []string {
	cfg := loadInhouseConfig(root)
	if cfg.AutoStopMin == 0 {
		return nil
	}
	if _, up := inhouseLiveCopies(inhouseResolveContext(cfg)); !up {
		return nil // v3a: the cluster is not answering -- nothing to stop, nothing to log
	}
	var stopped []string
	stopped = append(stopped, inhouseServerAutoStop(root, cfg, now)...)
	for _, j := range listInhouseImports(root) {
		if j.ServerID != "" { // shared server lifecycle is managed once, at Database servers
			continue
		}
		if j.Status != "done" || j.State != "running" || inhouseRegistered(root, j.Name) {
			continue
		}
		t, err := time.ParseInLocation("2006-01-02 15:04:05", j.Started, time.Local)
		if err != nil || now.Sub(t) < time.Duration(cfg.AutoStopMin)*time.Minute {
			continue
		}
		job := j
		msg := fmt.Sprintf("Stopped automatically after %d minutes (ADMIN: Inhouse auto-stop); its data is kept. Start it again when needed.", cfg.AutoStopMin)
		if _, errMsg := changeInhouseCopy(root, &job, "stop", msg); errMsg == "" {
			stopped = append(stopped, job.Name)
		}
	}
	return stopped
}

// ---- the Inhouse databases list (v2): every RunShore-owned instance, with its import's state ----

type inhouseLive struct {
	Replicas, Ready int
	Engine          string
	Customer        string
	Kind            string // "server" for a v3 database server (runshore.io/kind)
}

var inhouseLiveCache struct {
	sync.Mutex
	at   time.Time
	ctx  string
	data map[string]inhouseLive
	ok   bool
}

func inhouseLiveReset() {
	inhouseLiveCache.Lock()
	inhouseLiveCache.at = time.Time{}
	inhouseLiveCache.Unlock()
}

// inhouseEngineOfImage: the engine an instance runs, read from its image.
func inhouseEngineOfImage(image string) string {
	switch {
	case strings.Contains(image, "percona-server-mongodb"), strings.Contains(image, "mongo"):
		return "mongodb"
	case strings.Contains(image, "percona-server"), strings.Contains(image, "mysql"):
		return "mysql"
	case strings.Contains(image, "postgres"):
		return "postgresql"
	case strings.Contains(image, "sybase"):
		return "sybase"
	}
	return ""
}

// inhouseLiveCopies: the instances in namespace inhouse on the Inhouse cluster, by database name.
// Read at most every 10 s with a 4 s timeout, so a stopped cluster never slows the list down.
func inhouseLiveCopies(kctx string) (map[string]inhouseLive, bool) {
	inhouseLiveCache.Lock()
	defer inhouseLiveCache.Unlock()
	if kctx == "" {
		return nil, false
	}
	if inhouseLiveCache.ctx == kctx && time.Since(inhouseLiveCache.at) < 10*time.Second {
		return inhouseLiveCache.data, inhouseLiveCache.ok
	}
	data, ok := map[string]inhouseLive{}, false
	out, err := inhouseKubectl(kctx, "get", "statefulset", "-n", inhouseNamespace, "-l", "runshore.io/owner=inhouse", "-o", "json", "--request-timeout=4s")
	if err == nil {
		var list struct {
			Items []struct {
				Metadata struct {
					Labels map[string]string `json:"labels"`
				} `json:"metadata"`
				Spec struct {
					Replicas *int `json:"replicas"`
					Template struct {
						Spec struct {
							Containers []struct {
								Image string `json:"image"`
							} `json:"containers"`
						} `json:"spec"`
					} `json:"template"`
				} `json:"spec"`
				Status struct {
					ReadyReplicas int `json:"readyReplicas"`
				} `json:"status"`
			} `json:"items"`
		}
		if json.Unmarshal(out, &list) == nil {
			ok = true
			for _, it := range list.Items {
				name := it.Metadata.Labels["runshore.io/database"]
				if name == "" {
					continue
				}
				l := inhouseLive{Replicas: 1, Ready: it.Status.ReadyReplicas, Customer: it.Metadata.Labels["runshore.io/customer"], Kind: it.Metadata.Labels["runshore.io/kind"]}
				if it.Spec.Replicas != nil {
					l.Replicas = *it.Spec.Replicas
				}
				if len(it.Spec.Template.Spec.Containers) > 0 {
					l.Engine = inhouseEngineOfImage(it.Spec.Template.Spec.Containers[0].Image)
				}
				data[name] = l
			}
		}
	}
	inhouseLiveCache.at, inhouseLiveCache.ctx, inhouseLiveCache.data, inhouseLiveCache.ok = time.Now(), kctx, data, ok
	return data, ok
}

// inhouseCopyState: Copy and Note for a finished copy.
func inhouseCopyState(j *inhouseImport, kctx string, live map[string]inhouseLive, liveOK bool) (string, string) {
	target := j.Name
	if j.ServerID != "" {
		target = j.ServerID
	}
	if j.Context != "" && j.Context != kctx {
		state := j.State
		if state == "" {
			state = "running"
		}
		return state, "on " + j.Context + " (not the current Inhouse cluster): state as last recorded"
	}
	if !liveOK {
		state := j.State
		if state == "" {
			state = "running"
		}
		return state, "the Inhouse cluster is not answering: state as last recorded"
	}
	l, found := live[target]
	switch {
	case !found:
		return "missing", "no instance on " + kctx + ": drop it, then import again"
	case j.ServerID != "" && l.Kind != "server":
		return "missing", "the recorded shared server is not present as a server StatefulSet"
	case l.Replicas == 0:
		if j.ServerID != "" {
			return "stopped", "shared server is stopped; start it in Database servers to use this database"
		}
		return "stopped", "its data is kept; Start it to use it"
	case l.Ready < l.Replicas:
		return "starting", ""
	}
	return "running", ""
}

// inhouseDBViews adds to the Inhouse list what the stored records alone miss: the copy state of finished
// imports, imports in progress or failed (their instance may still run), and orphan instances (no import).
func inhouseDBViews(root string, views []customerDBView) []customerDBView {
	jobs := listInhouseImports(root)
	kctx := inhouseResolveContext(loadInhouseConfig(root))
	live, liveOK := inhouseLiveCopies(kctx)
	byName := map[string]*inhouseImport{}
	for i := range jobs {
		byName[jobs[i].Name] = &jobs[i]
	}
	seen := map[string]bool{}
	for i := range views {
		v := &views[i]
		if normaliseDBOwner(v.Owner) != OwnerInhouse {
			continue
		}
		seen[v.Name] = true
		if j := byName[v.Name]; j != nil {
			v.ImportID = j.ID
			v.ServerID = j.ServerID
			v.Copy, v.Note = inhouseCopyState(j, kctx, live, liveOK)
		} else if l, found := live[v.Name]; found {
			v.Copy, v.Note = "running", "instance found on "+kctx
			if l.Replicas == 0 {
				v.Copy = "stopped"
			}
		}
	}
	for _, j := range jobs {
		if seen[j.Name] {
			continue
		}
		seen[j.Name] = true
		rec := customerDB{Customer: j.Customer, Name: j.Name, Engine: j.Engine, Direction: "pull", Location: "another", Owner: OwnerInhouse, Environment: "test"}
		v := customerDBView{customerDB: rec, Context: dbContext(OwnerInhouse), ImportID: j.ID, ServerID: j.ServerID, Pending: true}
		stage := ""
		for _, s := range j.Stages {
			if s.Status == "running" || s.Status == "failed" {
				stage = s.Name
			}
		}
		switch j.Status {
		case "failed", "done":
			v.Copy, v.Note = "failed", "import failed"
			if stage != "" {
				v.Note += " at " + stage
			}
			liveName := j.Name
			if j.ServerID != "" {
				liveName = j.ServerID
			}
			if _, running := live[liveName]; running {
				if j.ServerID != "" {
					v.Note += "; shared server remains running; Drop removes only this database"
				} else {
					v.Note += "; its instance still runs and uses memory: Drop it"
				}
			} else {
				v.Note += "; Drop it, then import again"
			}
		default:
			v.Copy, v.Note = "importing", "import "+j.Status
			if stage != "" {
				v.Note += " (" + stage + ")"
			}
		}
		views = append(views, v)
	}
	if liveOK {
		for name, l := range live {
			if seen[name] || l.Kind == "server" { // a database server is shown in Database servers, not here
				continue
			}
			rec := customerDB{Customer: l.Customer, Name: name, Engine: l.Engine, Direction: "pull", Location: "another", Owner: OwnerInhouse, Environment: "test"}
			views = append(views, customerDBView{customerDB: rec, Context: dbContext(OwnerInhouse), Pending: true, Copy: "orphan",
				Note: "an instance on " + kctx + " with no import (left by a restart or made by hand): Drop removes it"})
		}
	}
	return views
}

// dropInhouseOrphanHandler: DELETE /api/v1/inhouse/orphans/:database -- removes an instance that has no
// import and no record (its StatefulSet, Service, Secret and storage). Anything else is refused.
func dropInhouseOrphanHandler(c *gin.Context) {
	if inhouseWorkspaceRefused(c) {
		return
	}
	root, err := customerDBRoot()
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "repository root not found"})
		return
	}
	name := c.Param("database")
	if !inhouseImportName.MatchString(name) {
		c.JSON(http.StatusBadRequest, gin.H{"error": "Not an Inhouse database name."})
		return
	}
	for _, j := range listInhouseImports(root) {
		if j.Name == name {
			c.JSON(http.StatusConflict, gin.H{"error": name + " has an import: drop it in Import."})
			return
		}
	}
	customerDBMu.Lock()
	list, _ := loadCustomerDBs(root)
	customerDBMu.Unlock()
	for _, db := range list {
		if db.Name == name {
			c.JSON(http.StatusConflict, gin.H{"error": name + " is a database record, not an orphan."})
			return
		}
	}
	kctx := inhouseResolveContext(loadInhouseConfig(root))
	inhouseLiveReset()
	if live, ok := inhouseLiveCopies(kctx); !ok {
		c.JSON(http.StatusServiceUnavailable, gin.H{"error": "The Inhouse cluster " + kctx + " is not answering."})
		return
	} else if l, found := live[name]; !found {
		c.JSON(http.StatusNotFound, gin.H{"error": "No Inhouse instance called " + name + " on " + kctx + "."})
		return
	} else if l.Kind == "server" {
		c.JSON(http.StatusConflict, gin.H{"error": name + " is a database server: drop it in Database servers."})
		return
	}
	inhouseOpMu.Lock()
	_, err = inhouseKubectl(kctx, "delete", "statefulset,service,secret,pvc", "-n", inhouseNamespace, "-l", "runshore.io/owner=inhouse,runshore.io/database="+name, "--ignore-not-found", "--wait=false")
	inhouseOpMu.Unlock()
	inhouseLiveReset()
	if err != nil {
		c.JSON(http.StatusUnprocessableEntity, gin.H{"error": "Could not remove " + name + " from " + kctx + "."})
		return
	}
	c.JSON(http.StatusOK, gin.H{"message": "Dropped the orphan " + name + " on " + kctx + " (its instance, storage and Secret)."})
}
