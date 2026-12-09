package routes

import (
	"bufio"
	"encoding/json"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"

	"database-assessment-platform/execution"

	"github.com/gin-gonic/gin"
)

// ContainerStat represents one row of live resource usage -- either a
// Docker container or a Kubernetes pod, normalized to the same shape
// so the frontend can render both scopes in one table.
type ContainerStat struct {
	Name    string `json:"name"`
	Scope   string `json:"scope"`
	CPUPct  string `json:"cpu_pct"`
	Mem     string `json:"mem"`
	NetIO   string `json:"net_io"`
	BlockIO string `json:"block_io"`
}

type scopeEntry struct {
	PlatformType string `json:"platform_type"`
	KubeContext  string `json:"kube_context"`
}

// resolveKubeContext reads the SAME canonical shared/config/scopes.json
// that resolve_scope.sh (bash) and platform_kubernetes.go already treat
// as the single source of truth for scope -> kubectl context. Avoids
// creating a third, independent copy of this mapping (proxy.js has its
// own SCOPE_CONTEXT_MAP in JS -- that one predates scopes.json and
// hasn't been migrated to read from it yet, a known, separate cleanup
// item, not duplicated further by this endpoint).
func resolveKubeContext(scope string) (string, error) {
	repoRoot, err := execution.RepositoryRoot()
	if err != nil {
		return "", err
	}

	data, err := os.ReadFile(filepath.Join(repoRoot, "shared/config/scopes.json"))
	if err != nil {
		return "", err
	}

	var table map[string]json.RawMessage
	if err := json.Unmarshal(data, &table); err != nil {
		return "", err
	}

	raw, ok := table[scope]
	if !ok {
		// "kubernetes" scope deliberately has no entry in scopes.json --
		// per the platform's own model, it means "whatever context is
		// currently active," not a specific named one. Empty string
		// here means "no --context flag," which is the correct
		// behavior for that scope.
		return "", nil
	}

	var entry scopeEntry
	if err := json.Unmarshal(raw, &entry); err != nil {
		return "", err
	}

	return matchKubeContext(entry.KubeContext), nil
}

// matchKubeContext: cloud contexts carry the account / project in their name,
// so use this machine's context for the cluster (exact name, EKS ARN
// ".../<name>", GKE "gke_..._<name>"); the name itself when none matches.
func matchKubeContext(name string) string {
	if name == "" {
		return name
	}
	out, err := exec.Command("kubectl", "config", "get-contexts", "-o", "name").Output()
	if err != nil {
		return name
	}
	return pickKubeContext(name, strings.Split(string(out), "\n"))
}

func pickKubeContext(name string, contexts []string) string {
	for _, c := range contexts {
		if strings.TrimSpace(c) == name {
			return name
		}
	}
	for _, c := range contexts {
		c = strings.TrimSpace(c)
		if strings.HasSuffix(c, "/"+name) || strings.HasSuffix(c, "_"+name) {
			return c
		}
	}
	return name
}

// RegisterStats registers the live resource-stats endpoint.
func RegisterStats(r *gin.Engine) {
	stats := r.Group("/api/v1/stats")

	stats.GET("/live", func(c *gin.Context) {
		scope := strings.ToLower(strings.TrimSpace(c.Query("scope")))
		if scope == "" {
			scope = "kubernetes"
		}

		var results []ContainerStat

		if scope == "docker" {
			out, err := exec.Command(
				"docker", "stats", "--no-stream",
				"--format", "{{.Name}}|{{.CPUPerc}}|{{.MemUsage}}|{{.NetIO}}|{{.BlockIO}}",
			).Output()

			if err != nil {
				c.JSON(http.StatusOK, gin.H{
					"success": false,
					"error":   err.Error(),
					"stats":   []ContainerStat{},
				})
				return
			}

			scanner := bufio.NewScanner(strings.NewReader(string(out)))
			for scanner.Scan() {
				parts := strings.Split(scanner.Text(), "|")
				if len(parts) != 5 {
					continue
				}
				results = append(results, ContainerStat{
					Name:    strings.TrimSpace(parts[0]),
					Scope:   "docker",
					CPUPct:  strings.TrimSpace(parts[1]),
					Mem:     strings.TrimSpace(parts[2]),
					NetIO:   strings.TrimSpace(parts[3]),
					BlockIO: strings.TrimSpace(parts[4]),
				})
			}
		} else {
			kubeContext, ctxErr := resolveKubeContext(scope)

			args := []string{"top", "pods", "-A", "--no-headers"}
			if kubeContext != "" {
				args = append(args, "--context="+kubeContext)
			}

			out, err := exec.Command("kubectl", args...).Output()
			if err != nil {
				errMsg := err.Error()
				if ctxErr != nil {
					errMsg = ctxErr.Error() + "; " + errMsg
				}
				c.JSON(http.StatusOK, gin.H{
					"success": false,
					"error":   errMsg,
					"stats":   []ContainerStat{},
				})
				return
			}

			scanner := bufio.NewScanner(strings.NewReader(string(out)))
			for scanner.Scan() {
				fields := strings.Fields(scanner.Text())
				// kubectl top pods -A columns: NAMESPACE NAME CPU(cores) MEMORY(bytes)
				if len(fields) < 4 {
					continue
				}
				results = append(results, ContainerStat{
					Name:    fields[0] + "/" + fields[1],
					Scope:   scope,
					CPUPct:  fields[2],
					Mem:     fields[3],
					NetIO:   "-",
					BlockIO: "-",
				})
			}
		}

		if results == nil {
			results = []ContainerStat{}
		}

		c.JSON(http.StatusOK, gin.H{
			"success": true,
			"stats":   results,
		})
	})
}
