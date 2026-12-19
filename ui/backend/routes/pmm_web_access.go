package routes

import (
	"context"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
	"time"

	"database-assessment-platform/execution"

	"github.com/gin-gonic/gin"
)

// PMM local web access for the Kubernetes-backed scopes (kubernetes, aws,
// azure, gcp).
//
// PMM runs inside the cluster; the browser reaches it through a local
// kubectl port-forward (127.0.0.1:18443) owned by
// observability/pmm/deploy/kubernetes/web_access.sh. That tunnel can stop
// (laptop sleep, network blip, backend restart). The UI's OPEN PMM button
// calls POST /api/v1/pmm/web-access, which runs "web_access.sh start" --
// idempotent: nothing changes when the tunnel is up, it is (re)started when it
// is down -- and then the UI opens the URL.

const (
	pmmWebAccessAddr = "127.0.0.1:18443"
	pmmWebAccessURL  = "https://127.0.0.1:18443/graph/login"
)

var pmmWebAccessScript = filepath.Join(
	"observability", "pmm", "deploy", "kubernetes", "web_access.sh",
)

// pmmWebAccessStatus is read-only: RUNNING when something answers on the
// local PMM port, otherwise STOPPED.
func pmmWebAccessStatus(addr string) string {
	conn, err := net.DialTimeout("tcp", addr, 300*time.Millisecond)
	if err != nil {
		return "STOPPED"
	}
	_ = conn.Close()
	return "RUNNING"
}

// RegisterPMMWebAccess exposes POST /api/v1/pmm/web-access.
func RegisterPMMWebAccess(r *gin.Engine) {
	r.POST("/api/v1/pmm/web-access", ensurePMMWebAccess)
}

func ensurePMMWebAccess(c *gin.Context) {
	root, err := execution.RepositoryRoot()
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"ok":    false,
			"error": "repository root not found",
		})
		return
	}

	ctx, cancel := context.WithTimeout(context.Background(), 45*time.Second)
	defer cancel()

	cmd := exec.CommandContext(ctx, "bash", filepath.Join(root, pmmWebAccessScript), "start")
	cmd.Dir = root
	cmd.Env = os.Environ()
	if kubeContext, kerr := currentKubectlContext(); kerr == nil && kubeContext != "" {
		cmd.Env = append(cmd.Env, "KUBE_CONTEXT="+kubeContext)
	}
	// Own session: the tunnel must not die with the backend's process group
	// (e.g. when the stack is restarted from a terminal).
	cmd.SysProcAttr = &syscall.SysProcAttr{Setsid: true}

	output, runErr := cmd.CombinedOutput()
	text := string(output)

	if runErr != nil {
		c.JSON(http.StatusBadGateway, gin.H{
			"ok":     false,
			"status": pmmWebAccessStatus(pmmWebAccessAddr),
			"error":  lastLines(text, 4),
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"ok":      true,
		"status":  pmmWebAccessStatus(pmmWebAccessAddr),
		"url":     pmmWebAccessURL,
		"started": strings.Contains(text, "PMM LOCAL WEB ACCESS READY"),
	})
}

// lastLines returns the last n non-empty lines (the script's own [ERROR] text).
func lastLines(text string, n int) string {
	var lines []string
	for _, line := range strings.Split(text, "\n") {
		if strings.TrimSpace(line) != "" {
			lines = append(lines, strings.TrimSpace(line))
		}
	}
	if len(lines) > n {
		lines = lines[len(lines)-n:]
	}
	if len(lines) == 0 {
		return "PMM web access could not be started"
	}
	return strings.Join(lines, " | ")
}
