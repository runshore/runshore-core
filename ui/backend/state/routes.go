package state

import (
	"encoding/json"
	"fmt"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"

	"database-assessment-platform/scope"

	"github.com/gin-gonic/gin"
)

const (
	defaultEnvironment = "local"
	stateFilePath      = "ui/backend/data/state.json"
)

// RegisterRoutes registers the state API endpoints.
func RegisterRoutes(router *gin.Engine) {
	router.GET("/api/v1/state", getState)
	router.POST("/api/v1/state", saveState)
}

// getState returns persisted UI state enriched with live runtime discovery.
//
// The authoritative orchestration target is owned by scope.Service.
//
// docker:
//
//	Docker workload discovery.
//
// kubernetes:
//
//	Kubernetes pod discovery.
//
// multicloud:
//
//	Runtime discovery is intentionally empty until provider inventory
//	discovery is implemented.
//
// The legacy "target" response field is retained for frontend compatibility,
// but its value is derived from the authoritative scope.
func getState(c *gin.Context) {
	state := loadState()

	scopeService, err := scope.NewService()
	if err != nil {
		c.JSON(
			http.StatusInternalServerError,
			gin.H{
				"error": "unable to initialise scope service: " + err.Error(),
			},
		)
		return
	}

	currentScope, err := scopeService.Current()
	if err != nil {
		c.JSON(
			http.StatusInternalServerError,
			gin.H{
				"error": "unable to determine active scope: " + err.Error(),
			},
		)
		return
	}

	provider := strings.ToLower(strings.TrimSpace(currentScope.Provider))

	// Compatibility field only.
	// Scope service remains the authoritative source of truth.
	state["target"] = provider

	var runtimeFacts []map[string]string

	switch provider {
	case "docker":
		runtimeFacts = discoverDockerContainers()

	case "kubernetes":
		runtimeFacts = discoverKubernetesPods()

	case "multicloud":
		runtimeFacts = []map[string]string{}

	default:
		runtimeFacts = []map[string]string{}
	}

	state["containers"] = runtimeFacts
	state["running_containers"] = namesFromFacts(runtimeFacts)

	// FIX: database_status was previously served straight from the
	// persisted state.json blob, which is only ever written by explicit
	// UI actions (saveState()) -- it never gets corrected by anything
	// that observes real cluster state. Confirmed live this session:
	// after a MySQL/PXC Galera full-cluster-crash and manual recovery,
	// the actual cluster was genuinely healthy (wsrep_cluster_size: 3,
	// confirmed via direct mysql connection) while state.json still
	// held a stale "unknown" from before the crash, permanently
	// disabling the "Execute Database Pipeline" action in the UI with
	// no way to self-correct short of manually editing the file.
	//
	// database_status is now derived live from the same runtimeFacts
	// this handler already discovers on every request, for every scope
	// that has real discovery implemented -- so it self-heals on the
	// very next page load/poll after any crash, recovery, or manual
	// intervention, rather than requiring someone to notice and hand-
	// edit state.json again next time this happens.
	if database, ok := state["database"].(string); ok && database != "" {
		if derivedStatus, known := deriveDatabaseStatus(database, provider, runtimeFacts); known {
			state["database_status"] = derivedStatus
		}
		// If !known (e.g. multicloud, where no real discovery exists
		// yet), the persisted value from state.json is left as-is --
		// deliberately not fabricating a live status for scopes this
		// handler cannot actually observe.
	}

	c.JSON(http.StatusOK, state)
}

// deriveDatabaseStatus determines whether the given database is actually
// running right now, based on live discovery facts for the given provider.
//
// Returns (status, true) when this provider's discovery is real and the
// database's presence/absence can be determined with confidence.
// Returns ("", false) when this provider has no real discovery implemented
// (multicloud today), so the caller should leave any persisted value alone
// rather than report a fabricated status.
//
// Kubernetes namespace mappings below are confirmed directly from this
// session's live cluster (mysql, postgres, mongodb, sybase namespaces all
// observed and worked with directly). The Docker name-matching heuristic
// is best-effort only -- this session never confirmed Docker-scope
// container naming conventions, so it falls back to a simple substring
// match on the database name rather than an exact, verified pattern.
func deriveDatabaseStatus(database string, provider string, facts []map[string]string) (string, bool) {
	database = strings.ToLower(strings.TrimSpace(database))

	switch provider {
	case "kubernetes":
		namespace, ok := kubernetesNamespaceForDatabase(database)
		if !ok {
			return "", false
		}

		for _, fact := range facts {
			if fact["runtime"] != "kubernetes" {
				continue
			}

			if fact["namespace"] != namespace || !isKubernetesDatabasePod(database, fact["name"]) {
				continue
			}

			// discoverKubernetesPods() formats status as e.g.
			// "Running 4/4 ready, 2 restarts" -- a live pod's status
			// string always starts with its raw phase word.
			if strings.HasPrefix(fact["status"], "Running") {
				return "running", true
			}
		}

		return "stopped", true

	case "docker":
		containerName, ok := dockerContainerNameForDatabase(database)
		if !ok {
			return "", false
		}

		for _, fact := range facts {
			if fact["runtime"] != "docker" {
				continue
			}

			if strings.ToLower(fact["name"]) != containerName {
				continue
			}

			// Docker's own convention: docker ps Status starts with
			// "Up" for a running container, "Exited" for a stopped one.
			if strings.HasPrefix(fact["status"], "Up") {
				return "running", true
			}
		}

		return "stopped", true

	default:
		// multicloud and anything else: no real discovery implemented
		// yet. Do not fabricate a status.
		return "", false
	}
}

// kubernetesNamespaceForDatabase maps a database identifier to the
// Kubernetes namespace it deploys into. Confirmed directly this session
// against a live cluster for each of these four databases.
func kubernetesNamespaceForDatabase(database string) (string, bool) {
	switch database {
	case "mysql":
		return "mysql", true
	case "postgres", "postgresql":
		return "postgres", true
	case "mongodb", "mongo":
		return "mongodb", true
	case "sybase":
		return "sybase", true
	default:
		return "", false
	}
}

// dockerContainerNameForDatabase maps a database identifier to its Docker
// container name. Confirmed directly from each database's own deploy.sh
// (mysql, postgres) or its sourced env file (mongodb: shared/env/mongodb.env
// MONGODB_CONTAINER; sybase: db-platform/sybase/deploy/docker/deploy.sh
// CONTAINER_NAME, defaulting from SYBASE_CONTAINER) -- not guessed.
// isKubernetesDatabasePod recognises the database workload itself, not helper
// pods that happen to share its namespace (MinIO, operators, HAProxy, telemetry).
// These names are generated by the current RunShore Kubernetes manifests:
// PXC members, CNPG instances, PSMDB replica-set members and the ASE Deployment.
func isKubernetesDatabasePod(database, podName string) bool {
	database = strings.ToLower(strings.TrimSpace(database))
	podName = strings.ToLower(strings.TrimSpace(podName))

	switch database {
	case "mysql":
		return hasNumericPodOrdinal(podName, "pxc-db-pxc-")
	case "postgres", "postgresql":
		return hasNumericPodOrdinal(podName, "platform-postgres-")
	case "mongodb", "mongo":
		return hasNumericPodOrdinal(podName, "mongodb-psmdb-db-rs0-")
	case "sybase":
		suffix, ok := strings.CutPrefix(podName, "platform-sybase-")
		if !ok {
			return false
		}
		parts := strings.Split(suffix, "-")
		return len(parts) == 2 && isKubernetesNameToken(parts[0]) && isKubernetesNameToken(parts[1])
	default:
		return false
	}
}

func hasNumericPodOrdinal(podName, prefix string) bool {
	suffix, ok := strings.CutPrefix(podName, prefix)
	if !ok || suffix == "" {
		return false
	}
	for _, r := range suffix {
		if r < '0' || r > '9' {
			return false
		}
	}
	return true
}

func isKubernetesNameToken(value string) bool {
	if value == "" {
		return false
	}
	for _, r := range value {
		if !((r >= 'a' && r <= 'z') || (r >= '0' && r <= '9')) {
			return false
		}
	}
	return true
}

func dockerContainerNameForDatabase(database string) (string, bool) {
	switch database {
	case "mysql":
		return "mysql-assessment", true
	case "postgres", "postgresql":
		return "postgres-assessment", true
	case "mongodb", "mongo":
		return "mongodb-assessment", true
	case "sybase":
		return "sybase-assessment", true
	default:
		return "", false
	}
}

// saveState persists legacy/UI state.
//
// Orchestration scope is not authoritative here. The authoritative provider
// is managed by the scope API and is reapplied by getState().
func saveState(c *gin.Context) {
	body, err := c.GetRawData()
	if err != nil {
		c.JSON(
			http.StatusBadRequest,
			gin.H{
				"error": err.Error(),
			},
		)
		return
	}

	if err := os.MkdirAll(filepath.Dir(stateFilePath), 0755); err != nil {
		c.JSON(
			http.StatusInternalServerError,
			gin.H{
				"error": err.Error(),
			},
		)
		return
	}

	if err := os.WriteFile(stateFilePath, body, 0644); err != nil {
		c.JSON(
			http.StatusInternalServerError,
			gin.H{
				"error": err.Error(),
			},
		)
		return
	}

	c.JSON(
		http.StatusOK,
		gin.H{
			"status": "state saved",
		},
	)
}

func loadState() map[string]interface{} {
	state := map[string]interface{}{
		"environment": defaultEnvironment,
	}

	data, err := os.ReadFile(stateFilePath)
	if err != nil {
		return state
	}

	if err := json.Unmarshal(data, &state); err != nil {
		return map[string]interface{}{
			"environment": defaultEnvironment,
		}
	}

	return state
}

// discoverDockerContainers discovers workload containers from the local
// Docker runtime.
//
// Containers that exist solely to implement a local Kubernetes cluster are
// classified as orchestrator infrastructure and excluded from the Docker
// workload feed.
func discoverDockerContainers() []map[string]string {
	cmd := exec.Command(
		"docker",
		"ps",
		"--format",
		"{{.ID}}|{{.Image}}|{{.Status}}|{{.Names}}",
	)

	output, err := cmd.Output()
	if err != nil {
		return []map[string]string{}
	}

	containers := make([]map[string]string, 0)

	for _, line := range strings.Split(string(output), "\n") {
		line = strings.TrimSpace(line)

		if line == "" {
			continue
		}

		fields := strings.SplitN(line, "|", 4)

		if len(fields) != 4 {
			continue
		}

		id := strings.TrimSpace(fields[0])
		image := strings.TrimSpace(fields[1])
		status := strings.TrimSpace(fields[2])
		name := strings.TrimSpace(fields[3])

		if isKubernetesInfrastructureContainer(name, image) {
			continue
		}

		containers = append(
			containers,
			map[string]string{
				"id":        id,
				"image":     image,
				"status":    status,
				"name":      name,
				"namespace": "",
				"runtime":   "docker",
				"kind":      "container",
			},
		)
	}

	return containers
}

// isKubernetesInfrastructureContainer identifies Docker containers whose
// purpose is to provide the local Kubernetes runtime.
//
// These containers still exist in Docker and are not modified or stopped.
// They are simply excluded from the Docker workload inventory.
func isKubernetesInfrastructureContainer(name string, image string) bool {
	name = strings.ToLower(strings.TrimSpace(name))
	image = strings.ToLower(strings.TrimSpace(image))

	// Minikube Docker driver.
	if name == "minikube" {
		return true
	}

	if strings.Contains(image, "gcr.io/k8s-minikube/kicbase") {
		return true
	}

	// k3d infrastructure containers.
	if strings.HasPrefix(name, "k3d-") {
		return true
	}

	if strings.Contains(image, "ghcr.io/k3d-io/k3d-tools") {
		return true
	}

	if strings.Contains(image, "ghcr.io/k3d-io/k3d-proxy") {
		return true
	}

	return false
}

// discoverKubernetesPods discovers pods from the currently active kubectl
// context across all namespaces.
func discoverKubernetesPods() []map[string]string {
	cmd := exec.Command(
		"kubectl",
		"get",
		"pods",
		"--all-namespaces",
		"-o",
		"json",
	)

	output, err := cmd.Output()
	if err != nil {
		return []map[string]string{}
	}

	var podList struct {
		Items []struct {
			Metadata struct {
				Name      string `json:"name"`
				Namespace string `json:"namespace"`
				UID       string `json:"uid"`
			} `json:"metadata"`

			Spec struct {
				Containers []struct {
					Image string `json:"image"`
				} `json:"containers"`
			} `json:"spec"`

			Status struct {
				Phase             string `json:"phase"`
				ContainerStatuses []struct {
					Ready        bool `json:"ready"`
					RestartCount int  `json:"restartCount"`
				} `json:"containerStatuses"`
			} `json:"status"`
		} `json:"items"`
	}

	if err := json.Unmarshal(output, &podList); err != nil {
		return []map[string]string{}
	}

	pods := make([]map[string]string, 0, len(podList.Items))

	for _, pod := range podList.Items {
		image := ""

		if len(pod.Spec.Containers) > 0 {
			image = pod.Spec.Containers[0].Image
		}

		ready := 0
		restarts := 0

		for _, containerStatus := range pod.Status.ContainerStatuses {
			if containerStatus.Ready {
				ready++
			}

			restarts += containerStatus.RestartCount
		}

		status := pod.Status.Phase

		if len(pod.Status.ContainerStatuses) > 0 {
			status = fmt.Sprintf(
				"%s %d/%d ready",
				status,
				ready,
				len(pod.Status.ContainerStatuses),
			)

			if restarts > 0 {
				status = fmt.Sprintf(
					"%s, %d restarts",
					status,
					restarts,
				)
			}
		}

		pods = append(
			pods,
			map[string]string{
				"id":        pod.Metadata.UID,
				"image":     image,
				"status":    status,
				"name":      pod.Metadata.Name,
				"namespace": pod.Metadata.Namespace,
				"runtime":   "kubernetes",
				"kind":      "pod",
			},
		)
	}

	return pods
}

func namesFromFacts(facts []map[string]string) []string {
	names := make([]string, 0, len(facts))

	for _, fact := range facts {
		name := strings.TrimSpace(fact["name"])

		if name == "" {
			continue
		}

		names = append(names, name)
	}

	return names
}
