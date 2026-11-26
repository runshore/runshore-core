package routes

// dbplat-client-apps: the Apps tab (WordPress, IDURAR, Django, Customer Orders).
//
// Status is read directly -- is the app's port answering, is its database link
// (port-forward) answering, is its workload running (PID file + the process's
// own command line, the same check each workload.sh makes) -- so polling it
// runs no script and writes no report file.
//
// Actions run only the existing scripts, through the same background runner as
// the database actions (execution.RunScriptAsync: one run per command, audit
// log under runtime/executions):
//   start / stop                 tools/client-apps/runshore_apps.sh start|stop <app>
//   workload-start / -stop       tools/client-apps/<dir>/workload.sh start --minutes 5 | stop
// Nothing from the request is put into a command: the app and the action are
// looked up in fixed tables. The apps run on the local Kubernetes scope
// (minikube), whatever scope the UI shows.

import (
	"fmt"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"

	"database-assessment-platform/execution"

	"github.com/gin-gonic/gin"
)

type clientApp struct {
	ID       string   `json:"id"`
	Name     string   `json:"name"`
	Database string   `json:"database"`
	Dir      string   `json:"-"`
	URL      string   `json:"url"`
	AppPort  int      `json:"app_port"`
	DBPort   int      `json:"db_port"`
	Markers  []string `json:"-"` // every marker must be in the workload's command line
}

var clientApps = []clientApp{
	{ID: "wordpress", Name: "WordPress", Database: "MySQL", Dir: "wordpress",
		URL: "http://127.0.0.1:8088/", AppPort: 8088, DBPort: 3307,
		Markers: []string{"wordpress/workload.php"}},
	{ID: "idurar", Name: "IDURAR ERP/CRM", Database: "MongoDB", Dir: "idurar",
		URL: "http://localhost:3000/", AppPort: 3000, DBPort: 27018,
		Markers: []string{"idurar/workload.js"}},
	{ID: "django", Name: "Django", Database: "PostgreSQL", Dir: "django",
		URL: "http://127.0.0.1:8001/admin/", AppPort: 8001, DBPort: 5433,
		Markers: []string{"runshore_workload run"}},
	{ID: "sybasejava", Name: "Customer Orders (Spring Boot)", Database: "SAP ASE", Dir: "sybase-java",
		URL: "http://127.0.0.1:8082/", AppPort: 8082, DBPort: 15000,
		Markers: []string{"sybase-customer-orders", "profiles.active=workload"}},
}

// Replaceable in tests.
var (
	clientAppPortOpen = func(port int) bool {
		// dbplat-client-apps-ipv6: a server started on "localhost" (Vite: IDURAR's
		// frontend) may listen on ::1 only, so try both loopback addresses.
		for _, host := range []string{"127.0.0.1", "::1"} {
			conn, err := net.DialTimeout("tcp", net.JoinHostPort(host, strconv.Itoa(port)), 400*time.Millisecond)
			if err == nil {
				conn.Close()
				return true
			}
		}
		return false
	}
	clientAppProcessCommand = func(pid int) string {
		if err := syscall.Kill(pid, 0); err != nil && err != syscall.EPERM {
			return ""
		}
		out, err := exec.Command("ps", "-o", "command=", "-p", strconv.Itoa(pid)).Output()
		if err != nil {
			return ""
		}
		return strings.TrimSpace(string(out))
	}
	// The background runner; tests replace it so no script really runs.
	clientAppRun      = execution.RunScriptAsync
	clientAppStateDir = func() string {
		home, err := os.UserHomeDir()
		if err != nil {
			return ""
		}
		return filepath.Join(home, ".runshore-apps")
	}
)

func findClientApp(id string) (clientApp, bool) {
	for _, a := range clientApps {
		if a.ID == id {
			return a, true
		}
	}
	return clientApp{}, false
}

// clientAppWorkloadPID returns the running workload's PID, or 0.
func clientAppWorkloadPID(a clientApp) int {
	dir := clientAppStateDir()
	if dir == "" {
		return 0
	}
	data, err := os.ReadFile(filepath.Join(dir, a.ID+"-workload.pid"))
	if err != nil {
		return 0
	}
	pid, err := strconv.Atoi(strings.TrimSpace(string(data)))
	if err != nil || pid <= 1 {
		return 0
	}
	cmd := clientAppProcessCommand(pid)
	if cmd == "" {
		return 0
	}
	for _, m := range a.Markers {
		if !strings.Contains(cmd, m) {
			return 0
		}
	}
	return pid
}

// clientAppScript maps an action to its fixed command (run from the repo root).
func clientAppScript(a clientApp, action string) (string, bool) {
	const base = "tools/client-apps/"
	switch action {
	case "start":
		// The tab has its own Open button: no browser window from the script.
		return "RUNSHORE_NO_BROWSER=1 bash " + base + "runshore_apps.sh start " + a.ID, true
	case "stop":
		return "bash " + base + "runshore_apps.sh stop " + a.ID, true
	case "workload-start":
		return "bash " + base + a.Dir + "/workload.sh start --minutes 5", true
	case "workload-stop":
		return "bash " + base + a.Dir + "/workload.sh stop", true
	}
	return "", false
}

type clientAppStatus struct {
	clientApp
	AppUp       bool `json:"app_up"`
	DBLinkUp    bool `json:"db_link_up"`
	WorkloadPID int  `json:"workload_pid"`
}

// RegisterClientApps registers the Apps tab's routes.
func RegisterClientApps(r *gin.Engine) {
	g := r.Group("/api/v1/client-apps")

	g.GET("", func(c *gin.Context) {
		out := make([]clientAppStatus, 0, len(clientApps))
		for _, a := range clientApps {
			out = append(out, clientAppStatus{
				clientApp:   a,
				AppUp:       clientAppPortOpen(a.AppPort),
				DBLinkUp:    clientAppPortOpen(a.DBPort),
				WorkloadPID: clientAppWorkloadPID(a),
			})
		}
		c.JSON(http.StatusOK, gin.H{
			"apps":       out,
			"checked_at": time.Now().UTC().Format(time.RFC3339),
			"scope":      "kubernetes",
		})
	})

	g.GET("/executions/:execution_id", func(c *gin.Context) {
		execution.GetExecution(c.Param("execution_id"), c)
	})

	g.POST("/:app/:action", func(c *gin.Context) {
		a, ok := findClientApp(c.Param("app"))
		if !ok {
			c.JSON(http.StatusBadRequest, gin.H{"error": "unknown app"})
			return
		}
		script, ok := clientAppScript(a, c.Param("action"))
		if !ok {
			c.JSON(http.StatusBadRequest, gin.H{"error": fmt.Sprintf("unknown action for %s", a.Name)})
			return
		}
		clientAppRun(script, c)
	})
}
