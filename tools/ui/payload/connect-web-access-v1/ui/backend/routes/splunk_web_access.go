package routes

import (
	"context"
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

// Splunk local web access for local Kubernetes (Connect > Splunk > Start
// access). Same pattern as pmm_web_access.go.
//
// Splunk Web runs inside the cluster; the browser reaches it through a local
// kubectl port-forward (localhost:18000) owned by
// observability/splunk/deploy/kubernetes/web_access.sh. That tunnel can stop
// (laptop sleep, network blip, VM or backend restart). POST
// /api/v1/splunk/web-access runs "web_access.sh start" -- idempotent: nothing
// changes when the tunnel is healthy, it is (re)started when it is not.
//
// On the Mac the VM must also pass port 18000 to the Mac (Lima portForwards,
// set by scripts/install/macos_lima.sh).

const (
	splunkWebAccessAddr = "127.0.0.1:18000"
	splunkWebAccessURL  = "http://localhost:18000/"
)

var splunkWebAccessScript = filepath.Join(
	"observability", "splunk", "deploy", "kubernetes", "web_access.sh",
)

// RegisterSplunkWebAccess exposes POST /api/v1/splunk/web-access.
func RegisterSplunkWebAccess(r *gin.Engine) {
	r.POST("/api/v1/splunk/web-access", ensureSplunkWebAccess)
}

func ensureSplunkWebAccess(c *gin.Context) {
	root, err := execution.RepositoryRoot()
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"ok":    false,
			"error": "repository root not found",
		})
		return
	}

	// Splunk Web can take up to ~20 s to answer after the tunnel starts.
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()

	cmd := exec.CommandContext(ctx, "bash", filepath.Join(root, splunkWebAccessScript), "start")
	cmd.Dir = root
	cmd.Env = os.Environ()
	if kubeContext, kerr := currentKubectlContext(); kerr == nil && kubeContext != "" {
		cmd.Env = append(cmd.Env, "KUBE_CONTEXT="+kubeContext)
	}
	// Own session: the tunnel must not die with the backend's process group.
	cmd.SysProcAttr = &syscall.SysProcAttr{Setsid: true}

	output, runErr := cmd.CombinedOutput()
	text := string(output)

	if runErr != nil {
		message := "Splunk web access could not be started"
		if strings.TrimSpace(text) != "" {
			message = lastLines(text, 4)
		}
		c.JSON(http.StatusBadGateway, gin.H{
			"ok":     false,
			"status": pmmWebAccessStatus(splunkWebAccessAddr),
			"error":  message,
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"ok":      true,
		"status":  pmmWebAccessStatus(splunkWebAccessAddr),
		"url":     splunkWebAccessURL,
		"started": strings.Contains(text, "port-forward started"),
	})
}
