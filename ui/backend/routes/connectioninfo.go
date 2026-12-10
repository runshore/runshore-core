package routes

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"os/exec"
	"sort"
	"strings"
	"time"

	platformpkg "database-assessment-platform/platform"
	"database-assessment-platform/scope"

	"github.com/gin-gonic/gin"
)

// RegisterConnectionInfo exposes scope-aware database and observability
// connection metadata.
//
// The selected orchestration scope is the source of truth:
//
//	docker -> live Docker runtime
//	kubernetes/aws/azure/gcp -> the Kubernetes context reconciled by scope
//
// Connection discovery is read-only. It never changes the active scope or
// Kubernetes context.
func RegisterConnectionInfo(r *gin.Engine) {
	r.GET("/api/v1/connection-info", func(c *gin.Context) {
		activeScope := strings.ToLower(strings.TrimSpace(c.Query("scope")))
		if activeScope == "" {
			var err error
			activeScope, err = currentScope()
			if err != nil {
				c.JSON(http.StatusInternalServerError, gin.H{
					"error":   "could not determine active scope",
					"details": err.Error(),
				})
				return
			}
		}

		activeProvider := scope.Normalize(activeScope)
		if !activeProvider.Valid() {
			c.JSON(http.StatusBadRequest, gin.H{
				"error": "unsupported scope",
				"scope": activeScope,
			})
			return
		}
		activeScope = activeProvider.String()

		switch activeScope {
		case "docker":
			databases, err := discoverDockerDatabaseConnections()
			if err != nil {
				c.JSON(http.StatusInternalServerError, gin.H{
					"error":         "docker database discovery failed",
					"details":       err.Error(),
					"databases":     []any{},
					"observability": gin.H{},
					"scope":         activeScope,
				})
				return
			}

			observability := discoverDockerObservability()
			attachDashboards(observability, databases) // dbplat-workload-dashboards
			c.JSON(http.StatusOK, gin.H{
				"scope":         activeScope,
				"databases":     databases,
				"observability": observability,
			})
			return

		default:
			databases, err := discoverKubernetesDatabaseConnections(activeScope)
			if err != nil {
				c.JSON(http.StatusInternalServerError, gin.H{
					"error":         "kubernetes database discovery failed",
					"details":       err.Error(),
					"databases":     []any{},
					"observability": gin.H{},
					"scope":         activeScope,
				})
				return
			}

			observability := discoverKubernetesObservability(activeScope)
			attachDashboards(observability, databases) // dbplat-workload-dashboards
			c.JSON(http.StatusOK, gin.H{
				"scope":         activeScope,
				"databases":     databases,
				"observability": observability,
			})
		}
	})

	// Retained for compatibility with existing callers. The endpoint now
	// resolves credentials against the active Kubernetes context.
	r.GET("/api/v1/connection-info/:platform/kubernetes", func(c *gin.Context) {
		platform := strings.ToLower(strings.TrimSpace(c.Param("platform")))

		activeScope, err := currentScope()
		if err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{
				"error": err.Error(),
			})
			return
		}

		if activeScope == "docker" {
			c.JSON(http.StatusBadRequest, gin.H{
				"error": "Kubernetes connection information is unavailable in docker scope",
			})
			return
		}

		info, ok := discoverKubernetesDatabase(platform, activeScope)
		if !ok {
			c.JSON(http.StatusNotFound, gin.H{
				"error":    "platform is not deployed in the current Kubernetes scope",
				"platform": platform,
				"scope":    activeScope,
			})
			return
		}

		c.JSON(http.StatusOK, info)
	})

	// Credential retrieval remains explicitly separated from normal
	// connection-info discovery so passwords are never returned in the
	// normal connection-info payload.
	//
	// FIX (confirmed live 2026-09-30): this route hard-coded the literal
	// path segment "kubernetes" -- any other scope (e.g. docker) never
	// matched at the Gin router level and 404'd before this handler ever
	// ran. The handler's own internal "docker unavailable" check below
	// was unreachable dead code for that exact failure. Confirmed live
	// for both PMM and Splunk under Docker scope. Now takes a real
	// :scope parameter from the URL -- matching the frontend, which
	// already sends the real per-block scope -- and branches on it,
	// rather than falling back to persisted backend scope state.
	r.GET("/api/v1/connection-info/:platform/:scope/credential", func(c *gin.Context) {
		platform := strings.ToLower(strings.TrimSpace(c.Param("platform")))
		scope := strings.ToLower(strings.TrimSpace(c.Param("scope")))

		if scope == "docker" {
			password, ok := discoverDockerCredential(platform)
			if !ok || password == "" {
				c.JSON(http.StatusNotFound, gin.H{
					"error":    "credential could not be retrieved",
					"platform": platform,
					"scope":    scope,
				})
				return
			}

			c.JSON(http.StatusOK, gin.H{
				"platform":   platform,
				"scope":      scope,
				"credential": password,
			})
			return
		}

		password, err := discoverKubernetesCredential(platform, scope)
		if err != nil || password == "" {
			c.JSON(http.StatusNotFound, gin.H{
				"error":    "credential could not be retrieved",
				"platform": platform,
				"scope":    scope,
			})
			return
		}

		c.JSON(http.StatusOK, gin.H{
			"platform":   platform,
			"scope":      scope,
			"credential": password,
		})
	})
}

// -----------------------------------------------------------------------------
// Scope
// -----------------------------------------------------------------------------

func currentScope() (string, error) {
	manager, err := scope.New()
	if err != nil {
		return "", err
	}

	state, err := manager.Get()
	if err != nil {
		return "", err
	}

	provider := scope.Normalize(strings.ToLower(strings.TrimSpace(state.Provider)))
	if !provider.Valid() {
		return "", fmt.Errorf(
			"persisted scope contains unsupported provider %q",
			state.Provider,
		)
	}

	return provider.String(), nil
}

// kubectlContextTimeout bounds `kubectl config current-context` (dbplat-kubectl-timeout,
// 24 Nov 2026). The command only reads the kubeconfig, but under memory pressure on
// Windows WSL2 it was seen to take 28 s, stalling Connection Info and the PMM web
// access request. A test may lower it.
var kubectlContextTimeout = 5 * time.Second

func currentKubectlContext() (string, error) {
	if !commandAvailable("kubectl") {
		return "", fmt.Errorf("kubectl is unavailable")
	}

	ctx, cancel := context.WithTimeout(context.Background(), kubectlContextTimeout)
	defer cancel()

	cmd := exec.CommandContext(
		ctx,
		"kubectl",
		"config",
		"current-context",
	)
	// After the deadline the process is killed; WaitDelay stops Output() from
	// waiting on pipes a child process may still hold open.
	cmd.WaitDelay = time.Second
	output, err := cmd.Output()

	if ctx.Err() == context.DeadlineExceeded {
		return "", fmt.Errorf(
			"kubectl config current-context took longer than %s (machine busy?)",
			kubectlContextTimeout,
		)
	}
	if err != nil {
		return "", fmt.Errorf(
			"could not determine active Kubernetes context: %w",
			err,
		)
	}

	contextName := strings.TrimSpace(string(output))
	if contextName == "" {
		return "", fmt.Errorf("active Kubernetes context is empty")
	}

	return contextName, nil
}

// -----------------------------------------------------------------------------
// Docker database discovery
// -----------------------------------------------------------------------------

type dockerContainerSummary struct {
	ID     string `json:"ID"`
	Name   string `json:"Names"`
	Image  string `json:"Image"`
	Status string `json:"Status"`
	State  string `json:"State"`
}

type dbConnectionInfo struct {
	Platform      string            `json:"platform"`
	Container     string            `json:"container,omitempty"`
	Pod           string            `json:"pod,omitempty"`
	Service       string            `json:"service,omitempty"`
	Namespace     string            `json:"namespace,omitempty"`
	Deployed      bool              `json:"deployed"`
	Scope         string            `json:"scope"`
	Env           map[string]string `json:"env,omitempty"`
	Ports         map[string]string `json:"ports,omitempty"`
	ShellCommand  string            `json:"shellCommand,omitempty"`
	PortForward   string            `json:"portForwardCommand,omitempty"`
	ClientCommand string            `json:"clientCommand,omitempty"`
	Username      string            `json:"username,omitempty"`
	SecretUsed    string            `json:"secretUsed,omitempty"`
	Error         string            `json:"error,omitempty"`
}

func discoverDockerDatabaseConnections() ([]dbConnectionInfo, error) {
	containers, err := listDockerContainers()
	if err != nil {
		return nil, err
	}

	results := make([]dbConnectionInfo, 0)

	for _, container := range containers {
		name := strings.TrimPrefix(container.Name, "/")

		if !isDockerDatabaseAssessmentContainer(name) {
			continue
		}

		platform := dockerAssessmentPlatform(name)
		if platform == "" {
			continue
		}

		entry := dbConnectionInfo{
			Platform:     platform,
			Container:    name,
			Deployed:     strings.EqualFold(container.State, "running"),
			Scope:        "docker",
			ShellCommand: "docker exec -it " + name + " bash",
		}

		inspect, inspectErr, found := platformpkg.InspectContainer(name)

		if inspectErr != nil {
			entry.Error = inspectErr.Error()
			results = append(results, entry)
			continue
		}

		if !found {
			entry.Deployed = false
			results = append(results, entry)
			continue
		}

		entry.Deployed = inspect.State.Running
		entry.Env = dockerEnvironment(inspect.Config.Env)
		entry.Username, _ = dockerDatabaseCredential(platform, inspect.Config.Env) // dbplat-conninfo-passwords
		entry.Ports = dockerPorts(inspect.NetworkSettings.Ports)

		results = append(results, entry)
	}

	sort.Slice(results, func(i, j int) bool {
		return results[i].Platform < results[j].Platform
	})

	return results, nil
}

func listDockerContainers() ([]dockerContainerSummary, error) {
	out, err := exec.Command(
		"docker",
		"ps",
		"--all",
		"--format",
		"{{json .}}",
	).Output()

	if err != nil {
		return nil, err
	}

	lines := strings.Split(strings.TrimSpace(string(out)), "\n")
	results := make([]dockerContainerSummary, 0)

	for _, line := range lines {
		line = strings.TrimSpace(line)
		if line == "" {
			continue
		}

		var item dockerContainerSummary

		if err := json.Unmarshal([]byte(line), &item); err != nil {
			return nil, err
		}

		results = append(results, item)
	}

	return results, nil
}

func isDockerDatabaseAssessmentContainer(name string) bool {
	if !strings.HasSuffix(name, "-assessment") {
		return false
	}

	if name == "splunk-assessment" ||
		name == "pmm-assessment" ||
		name == "pmm-server" ||
		strings.HasPrefix(name, "newrelic-") {
		return false
	}

	return true
}

func dockerAssessmentPlatform(containerName string) string {
	const suffix = "-assessment"

	if !strings.HasSuffix(containerName, suffix) {
		return ""
	}

	return strings.TrimSuffix(containerName, suffix)
}

func dockerEnvironment(environment []string) map[string]string {
	envMap := make(map[string]string)

	for _, kv := range environment {
		parts := strings.SplitN(kv, "=", 2)

		if len(parts) != 2 {
			continue
		}

		envMap[parts[0]] = redactSensitiveValue(parts[0], parts[1])
	}

	return envMap
}

func dockerPorts(
	ports map[string][]struct {
		HostIP   string `json:"HostIp"`
		HostPort string `json:"HostPort"`
	},
) map[string]string {
	result := make(map[string]string)

	for containerPort, bindings := range ports {
		if len(bindings) == 0 {
			continue
		}

		hostIP := bindings[0].HostIP
		hostPort := bindings[0].HostPort

		if hostIP == "" {
			hostIP = "0.0.0.0"
		}

		if hostPort == "" {
			continue
		}

		result[containerPort] = hostIP + ":" + hostPort
	}

	return result
}

// -----------------------------------------------------------------------------
// Kubernetes database discovery
// -----------------------------------------------------------------------------

type kubernetesDatabaseDefinition struct {
	Platform      string
	Namespace     string
	PodSelector   string
	Service       string
	ExecCommand   string
	PortForward   string
	ClientCommand string
	Username      string
	SecretHint    string
}

func kubernetesDatabaseDefinitions() []kubernetesDatabaseDefinition {
	return []kubernetesDatabaseDefinition{
		{
			Platform:      "postgres",
			Namespace:     "postgres",
			PodSelector:   "platform-postgres",
			Service:       "platform-postgres-rw",
			ExecCommand:   "kubectl exec -it platform-postgres-1 -n postgres -- psql -U postgres",
			PortForward:   "kubectl port-forward -n postgres svc/platform-postgres-rw 5432:5432",
			ClientCommand: "psql -h localhost -p 5432 -U app -d app",
			Username:      "app",
			SecretHint:    "platform-postgres-app",
		},
		{
			Platform:      "mysql",
			Namespace:     "mysql",
			PodSelector:   "pxc-db-pxc",
			Service:       "pxc-db-haproxy",
			ExecCommand:   "kubectl exec -it pxc-db-pxc-0 -n mysql -- mysql -uroot -p",
			PortForward:   "kubectl port-forward -n mysql svc/pxc-db-haproxy 3306:3306",
			ClientCommand: "mysql -h 127.0.0.1 -P 3306 -u root -p",
			Username:      "root",
			SecretHint:    "internal-pxc-db",
		},
		{
			Platform:      "mongodb",
			Namespace:     "mongodb",
			PodSelector:   "mongodb-psmdb-db-rs0",
			Service:       "mongodb-psmdb-db-rs0",
			ExecCommand:   "kubectl exec -it mongodb-psmdb-db-rs0-0 -n mongodb -- mongosh",
			PortForward:   "kubectl port-forward -n mongodb svc/mongodb-psmdb-db-rs0 27017:27017",
			ClientCommand: "mongosh \"mongodb://localhost:27017/?directConnection=true\"",
			Username:      "clusterAdmin",
			SecretHint:    "internal-mongodb-psmdb-db-users",
		},
		{
			Platform:      "sybase",
			Namespace:     "sybase",
			PodSelector:   "platform-sybase",
			Service:       "platform-sybase",
			ExecCommand:   "kubectl exec -it <sybase-pod> -n sybase -- bash",
			PortForward:   "kubectl port-forward -n sybase svc/platform-sybase 5000:5000",
			ClientCommand: "isql -S localhost -p 5000 -U sa -P <password>",
			Username:      "sa",
			SecretHint:    "platform-sybase-credentials",
		},
	}
}

func discoverKubernetesDatabaseConnections(activeScope string) ([]dbConnectionInfo, error) {
	contextName, err := currentKubectlContext()
	if err != nil {
		return nil, err
	}

	results := make([]dbConnectionInfo, 0)

	for _, definition := range kubernetesDatabaseDefinitions() {
		info, ok := discoverKubernetesDatabaseWithContext(
			definition,
			activeScope,
			contextName,
		)

		if !ok {
			continue
		}

		results = append(results, info)
	}

	return results, nil
}

func discoverKubernetesDatabase(
	platform string,
	activeScope string,
) (gin.H, bool) {
	contextName, err := currentKubectlContext()
	if err != nil {
		return nil, false
	}

	for _, definition := range kubernetesDatabaseDefinitions() {
		if definition.Platform != platform {
			continue
		}

		info, ok := discoverKubernetesDatabaseWithContext(
			definition,
			activeScope,
			contextName,
		)

		if !ok {
			return nil, false
		}

		return kubernetesDatabaseToJSON(info), true
	}

	return nil, false
}

func discoverKubernetesDatabaseWithContext(
	definition kubernetesDatabaseDefinition,
	activeScope string,
	contextName string,
) (dbConnectionInfo, bool) {
	pods := kubectlOutput(
		contextName,
		"get",
		"pods",
		"-n",
		definition.Namespace,
		"-o",
		"jsonpath={range .items[*]}{.metadata.name}{\"|\"}{.status.phase}{\"\\n\"}{end}",
	)

	if pods == "" {
		return dbConnectionInfo{}, false
	}

	podName := ""
	running := false

	for _, line := range strings.Split(pods, "\n") {
		parts := strings.SplitN(strings.TrimSpace(line), "|", 2)
		if len(parts) != 2 {
			continue
		}

		// Only the database's own pods count. Other pods in the namespace
		// (e.g. MinIO, operators) must not mark the database as deployed.
		if definition.PodSelector != "" &&
			!strings.HasPrefix(parts[0], definition.PodSelector) {
			continue
		}

		if strings.EqualFold(parts[1], "Running") {
			podName = parts[0]
			running = true
			break
		}

		if podName == "" {
			podName = parts[0]
		}
	}

	if podName == "" {
		return dbConnectionInfo{}, false
	}

	service := definition.Service
	serviceExists := kubectlResourceExists(
		contextName,
		"service",
		definition.Namespace,
		service,
	)

	entry := dbConnectionInfo{
		Platform:  definition.Platform,
		Pod:       podName,
		Service:   service,
		Namespace: definition.Namespace,
		Deployed:  running,
		Scope:     activeScope,
		ShellCommand: buildExecCommand(
			definition.ExecCommand,
			execPodPlaceholder(definition.Platform),
			podName,
		),
		PortForward:   definition.PortForward,
		ClientCommand: definition.ClientCommand,
		Username:      definition.Username,
	}

	if !serviceExists {
		entry.Service = ""
		entry.PortForward = ""
	}

	secretName := findCredentialSecret(
		contextName,
		definition.Namespace,
		definition.SecretHint,
	)

	if secretName != "" {
		entry.SecretUsed = secretName
	}

	return entry, true
}

func kubernetesDatabaseToJSON(info dbConnectionInfo) gin.H {
	result := gin.H{
		"platform":  info.Platform,
		"deployed":  info.Deployed,
		"scope":     info.Scope,
		"namespace": info.Namespace,
		"pod":       info.Pod,
	}

	if info.Service != "" {
		result["service"] = info.Service
	}

	if info.Username != "" {
		result["username"] = info.Username
	}

	if info.SecretUsed != "" {
		result["secretUsed"] = info.SecretUsed
	}

	if info.ShellCommand != "" {
		result["execCommand"] = info.ShellCommand
	}

	if info.PortForward != "" {
		result["portForwardCommand"] = info.PortForward
	}

	if info.ClientCommand != "" {
		result["clientCommand"] = info.ClientCommand
	}

	return result
}

func execPodPlaceholder(platform string) string {
	if platform == "sybase" {
		return "<sybase-pod>"
	}

	return ""
}

// buildExecCommand substitutes the discovered pod name only when the template
// actually contains a placeholder. strings.Replace with an empty "old" string
// would otherwise PREPEND the pod name to the command.
func buildExecCommand(template, placeholder, podName string) string {
	if placeholder == "" || !strings.Contains(template, placeholder) {
		return template
	}
	return strings.Replace(template, placeholder, podName, 1)
}

// -----------------------------------------------------------------------------
// Kubernetes observability
// -----------------------------------------------------------------------------

func discoverKubernetesObservability(activeScope string) gin.H {
	contextName, err := currentKubectlContext()
	if err != nil {
		return gin.H{}
	}

	result := gin.H{}

	if splunk := discoverKubernetesSplunk(activeScope, contextName); splunk != nil {
		result["splunk"] = splunk
	}

	if pmm := discoverKubernetesPMM(activeScope, contextName); pmm != nil {
		result["pmm"] = pmm
	}

	if newrelic := discoverKubernetesNewRelic(activeScope, contextName); newrelic != nil {
		result["newrelic"] = newrelic
	}

	return result
}

func discoverDockerObservability() gin.H {
	result := gin.H{}

	if splunk := discoverDockerSplunk(); splunk != nil {
		result["splunk"] = splunk
	}

	if pmm := discoverDockerPMM(); pmm != nil {
		result["pmm"] = pmm
	}

	if newrelic := discoverDockerNewRelic(); newrelic != nil {
		result["newrelic"] = newrelic
	}

	return result
}

// discoverDockerCredential resolves the live runtime credential for a
// platform under Docker scope. Unlike Kubernetes scope there is no
// generic secret store to query here -- each platform's actual
// credential source differs -- so this is a small, explicit per-platform
// lookup rather than one generic mechanism. Confirmed live 2026-09-30
// against the actual deploy scripts for each platform listed.
func discoverDockerCredential(platform string) (string, bool) {
	switch platform {
	case "splunk":
		// observability/splunk/deploy/docker/deploy.sh starts the
		// container with -e SPLUNK_PASSWORD="${SPLUNK_ADMIN_PASSWORD}",
		// so the real, current password is directly readable from the
		// running container's own environment.
		info, err, found := platformpkg.InspectContainer("splunk-assessment")
		if err != nil || !found {
			return "", false
		}
		password := envValue(info.Config.Env, "SPLUNK_PASSWORD")
		return password, password != ""

	case "pmm":
		// observability/pmm/deploy/docker/deploy.sh starts the container
		// with no password-related env var at all. PMM Server's own
		// default admin credentials (per Percona's documentation) are
		// admin/admin, and nothing in this deploy path changes them.
		return "admin", true

	default:
		// dbplat-conninfo-passwords: database containers (<db>-assessment)
		info, err, found := platformpkg.InspectContainer(platform + "-assessment")
		if err != nil || !found {
			return "", false
		}
		_, password := dockerDatabaseCredential(platform, info.Config.Env)
		return password, password != ""
	}
}

// envValue returns the value for key from a Docker container's Env list
// (each entry is formatted "KEY=VALUE" per `docker inspect`), or "" if
// the key is not present.
func envValue(env []string, key string) string {
	prefix := key + "="
	for _, entry := range env {
		if strings.HasPrefix(entry, prefix) {
			return strings.TrimPrefix(entry, prefix)
		}
	}
	return ""
}

func discoverKubernetesSplunk(activeScope, contextName string) gin.H {
	const (
		namespace = "splunk"
		service   = "splunk-s1-standalone-service"
	)

	if !kubectlResourceExists(contextName, "service", namespace, service) {
		return nil
	}

	ready := kubectlResourceExists(
		contextName,
		"standalone",
		namespace,
		"s1",
	)

	status := "DEPLOYED"
	if ready {
		status = "READY"
	}

	secret := findCredentialSecret(
		contextName,
		namespace,
		"splunk-splunk-secret",
	)

	// dbplat-conninfo-loadbalancer
	splunkWebUI, splunkManaged := "http://localhost:18000/", true
	if lb := serviceLoadBalancerAddress(contextName, namespace, service); lb != "" {
		splunkWebUI, splunkManaged = "http://"+lb+":8000/", false
	}

	result := gin.H{
		"platform":           "splunk",
		"deployed":           true,
		"status":             status,
		"scope":              activeScope,
		"namespace":          namespace,
		"service":            service,
		"webUI":              splunkWebUI,
		"webPort":            "8000",
		"hecEndpoint":        service + "." + namespace + ".svc.cluster.local:8088",
		"apiEndpoint":        service + "." + namespace + ".svc.cluster.local:8089",
		"username":           "admin",
		"webAccessManaged":   splunkManaged,
		"webAccess":          pmmWebAccessStatus(splunkWebAccessAddr),
		"standaloneResource": "s1",
		"standaloneReady":    ready,
	}

	if secret != "" {
		result["secretUsed"] = secret
	}

	return result
}

func discoverKubernetesPMM(activeScope, contextName string) gin.H {
	const (
		namespace = "pmm"
		service   = "monitoring-service"
	)

	if !kubectlNamespaceExists(contextName, namespace) {
		return nil
	}

	status := "DEPLOYED"

	if kubectlResourceExists(
		contextName,
		"service",
		namespace,
		service,
	) &&
		kubectlResourceExists(
			contextName,
			"statefulset",
			namespace,
			"pmm",
		) {
		status = "READY"
	}

	// dbplat-conninfo-loadbalancer: clouds use the load balancer, local Kubernetes the port-forward
	pmmWebUI, pmmManaged := "https://127.0.0.1:18443/graph/login", true
	if lb := serviceLoadBalancerAddress(contextName, namespace, service); lb != "" {
		pmmWebUI, pmmManaged = "https://"+lb+"/graph/login", false
	}

	return gin.H{
		"platform":         "pmm",
		"deployed":         true,
		"status":           status,
		"scope":            activeScope,
		"namespace":        namespace,
		"service":          service,
		"webUI":            pmmWebUI,
		"endpoint":         service + "." + namespace + ".svc.cluster.local:443",
		"port":             "443",
		"localPort":        "18443",
		"username":         "admin",
		"secretUsed":       "pmm-secret",
		"webAccessManaged": pmmManaged,
		"webAccess":        pmmWebAccessStatus(pmmWebAccessAddr),
	}
}

func discoverKubernetesNewRelic(activeScope, contextName string) gin.H {
	if !kubectlNamespaceExists(contextName, "newrelic") {
		return nil
	}

	details, note := newRelicKubernetesDetails(contextName) // dbplat-conninfo-newrelic
	return gin.H{
		"platform":    "newrelic",
		"deployed":    true,
		"status":      "DEPLOYED",
		"scope":       activeScope,
		"namespace":   "newrelic",
		"webUI":       details["Web UI"],
		"env":         details,
		"execCommand": "kubectl get pods -n newrelic",
		"note":        note,
	}
}

func discoverDockerSplunk() gin.H {
	info, err, found := platformpkg.InspectContainer("splunk-assessment")

	if err != nil {
		return gin.H{
			"platform":  "splunk",
			"deployed":  false,
			"status":    "INSPECTION ERROR",
			"scope":     "docker",
			"container": "splunk-assessment",
			"error":     err.Error(),
		}
	}

	if !found {
		return nil
	}

	webPort := "18000"
	hecPort := "18088"

	if ports, ok := info.NetworkSettings.Ports["8000/tcp"]; ok && len(ports) > 0 {
		if ports[0].HostPort != "" {
			webPort = ports[0].HostPort
		}
	}

	if ports, ok := info.NetworkSettings.Ports["8088/tcp"]; ok && len(ports) > 0 {
		if ports[0].HostPort != "" {
			hecPort = ports[0].HostPort
		}
	}

	status := "STOPPED"
	if info.State.Running {
		status = "READY"
	}

	return gin.H{
		"platform":    "splunk",
		"deployed":    true,
		"status":      status,
		"scope":       "docker",
		"container":   "splunk-assessment",
		"webUI":       "http://localhost:" + webPort + "/",
		"webPort":     webPort,
		"hecEndpoint": "localhost:" + hecPort,
		"username":    "admin",
	}
}

func discoverDockerPMM() gin.H {
	info, err, found := platformpkg.InspectContainer("pmm-server")

	if err != nil {
		return gin.H{
			"platform":  "pmm",
			"deployed":  false,
			"status":    "INSPECTION ERROR",
			"scope":     "docker",
			"container": "pmm-server",
			"error":     err.Error(),
		}
	}

	if !found {
		return nil
	}

	webPort := "18443"

	if ports, ok := info.NetworkSettings.Ports["8443/tcp"]; ok && len(ports) > 0 {
		if ports[0].HostPort != "" {
			webPort = ports[0].HostPort
		}
	}

	status := "STOPPED"
	if info.State.Running {
		status = "READY"
	}

	return gin.H{
		"platform":  "pmm",
		"deployed":  true,
		"status":    status,
		"scope":     "docker",
		"container": "pmm-server",
		"webUI":     "https://localhost:" + webPort + "/",
		"webPort":   webPort,
		"username":  "admin",
	}
}

func discoverDockerNewRelic() gin.H {
	containers, err := listDockerContainers()
	if err != nil {
		return nil
	}

	integrationContainers := make([]string, 0)
	infraMonitorFound := false
	infraMonitorRunning := false

	for _, container := range containers {
		name := strings.TrimPrefix(container.Name, "/")

		if name == "newrelic-infra-monitor" {
			infraMonitorFound = true
			infraMonitorRunning = strings.EqualFold(container.State, "running")
			continue
		}

		if strings.HasPrefix(name, "newrelic-") {
			integrationContainers = append(integrationContainers, name)
		}
	}

	if !infraMonitorFound && len(integrationContainers) == 0 {
		return nil
	}

	status := "STOPPED"

	if infraMonitorRunning {
		status = "READY"
	} else if len(integrationContainers) > 0 {
		status = "DEPLOYED"
	}

	return gin.H{
		"platform":              "newrelic",
		"deployed":              true,
		"status":                status,
		"scope":                 "docker",
		"infrastructureMonitor": infraMonitorFound,
		"integrationContainers": integrationContainers,
		"note":                  "New Relic infrastructure monitoring and database integrations are discovered from the Docker runtime.",
	}
}

// -----------------------------------------------------------------------------
// Kubernetes credentials
// -----------------------------------------------------------------------------

func discoverKubernetesCredential(platform, activeScope string) (string, error) {
	contextName, err := currentKubectlContext()
	if err != nil {
		return "", err
	}

	// dbplat-conninfo-passwords: databases come from one table (all scopes)
	if src, ok := kubernetesCredentialSources[platform]; ok {
		return firstKubernetesSecret(contextName, src)
	}

	switch platform {
	case "splunk":
		return findPasswordFromNamespace(
			contextName,
			"splunk",
			"splunk-splunk-secret",
		)

	case "pmm":
		return getSecretPassword(
			contextName,
			"pmm",
			"pmm-secret",
			"PMM_ADMIN_PASSWORD",
		)

	default:
		return "", fmt.Errorf(
			"no Kubernetes credential configuration exists for %q",
			platform,
		)
	}
}

func getSecretPassword(
	contextName,
	namespace,
	secretName,
	key string,
) (string, error) {
	if secretName == "" {
		return "", fmt.Errorf("secret name is empty")
	}

	value := kubectlOutput(
		contextName,
		"get",
		"secret",
		secretName,
		"-n",
		namespace,
		"-o",
		"jsonpath={.data."+key+"}",
	)

	if value == "" {
		return "", fmt.Errorf(
			"secret %s/%s field %s was not found",
			namespace,
			secretName,
			key,
		)
	}

	decoded, err := decodeBase64(value)
	if err != nil {
		return "", fmt.Errorf(
			"failed to decode secret %s/%s: %w",
			namespace,
			secretName,
			err,
		)
	}

	return decoded, nil
}

func findPasswordFromNamespace(
	contextName,
	namespace,
	preferredSecret string,
) (string, error) {
	secretNames := []string{}

	if preferredSecret != "" {
		secretNames = append(secretNames, preferredSecret)
	}

	list := kubectlOutput(
		contextName,
		"get",
		"secrets",
		"-n",
		namespace,
		"-o",
		"jsonpath={range .items[*]}{.metadata.name}{\"\\n\"}{end}",
	)

	for _, name := range strings.Split(list, "\n") {
		name = strings.TrimSpace(name)
		if name == "" || containsString(secretNames, name) {
			continue
		}
		secretNames = append(secretNames, name)
	}

	for _, secretName := range secretNames {
		password := kubectlOutput(
			contextName,
			"get",
			"secret",
			secretName,
			"-n",
			namespace,
			"-o",
			"jsonpath={.data.password}",
		)

		if password == "" {
			continue
		}

		decoded, err := decodeBase64(password)
		if err == nil && decoded != "" {
			return decoded, nil
		}
	}

	return "", fmt.Errorf(
		"no password credential was found in namespace %s",
		namespace,
	)
}

func findCredentialSecret(
	contextName,
	namespace,
	preferredSecret string,
) string {
	if preferredSecret != "" &&
		kubectlResourceExists(
			contextName,
			"secret",
			namespace,
			preferredSecret,
		) {
		return preferredSecret
	}

	list := kubectlOutput(
		contextName,
		"get",
		"secrets",
		"-n",
		namespace,
		"-o",
		"jsonpath={range .items[*]}{.metadata.name}{\"\\n\"}{end}",
	)

	for _, name := range strings.Split(list, "\n") {
		name = strings.TrimSpace(name)
		if name == "" {
			continue
		}

		password := kubectlOutput(
			contextName,
			"get",
			"secret",
			name,
			"-n",
			namespace,
			"-o",
			"jsonpath={.data.password}",
		)

		if password != "" {
			return name
		}
	}

	return ""
}

// -----------------------------------------------------------------------------
// Kubernetes helpers
// -----------------------------------------------------------------------------

func kubectlResourceExists(
	contextName,
	kind,
	namespace,
	name string,
) bool {
	if contextName == "" || kind == "" || name == "" {
		return false
	}

	args := []string{
		"get",
		kind,
		name,
	}

	if namespace != "" {
		args = append(args, "-n", namespace)
	}

	cmd := exec.Command(
		"kubectl",
		append([]string{"--context=" + contextName}, args...)...,
	)

	return cmd.Run() == nil
}

func kubectlNamespaceExists(
	contextName,
	namespace string,
) bool {
	return kubectlResourceExists(
		contextName,
		"namespace",
		"",
		namespace,
	)
}

func kubectlOutput(
	contextName string,
	args ...string,
) string {
	if contextName == "" {
		return ""
	}

	commandArgs := []string{
		"--context=" + contextName,
	}

	commandArgs = append(commandArgs, args...)

	output, err := exec.Command(
		"kubectl",
		commandArgs...,
	).Output()

	if err != nil {
		return ""
	}

	return strings.TrimSpace(string(output))
}

func commandAvailable(command string) bool {
	_, err := exec.LookPath(command)
	return err == nil
}

func decodeBase64(value string) (string, error) {
	out, err := exec.Command(
		"python3",
		"-c",
		"import base64,sys; print(base64.b64decode(sys.argv[1]).decode())",
		value,
	).Output()

	if err != nil {
		return "", err
	}

	return strings.TrimSpace(string(out)), nil
}

func containsString(values []string, target string) bool {
	for _, value := range values {
		if value == target {
			return true
		}
	}

	return false
}

// -----------------------------------------------------------------------------
// Sensitive Docker environment handling
// -----------------------------------------------------------------------------

func redactSensitiveValue(key, value string) string {
	k := strings.ToLower(key)

	sensitive := []string{
		"password",
		"passwd",
		"secret",
		"token",
		"api_key",
		"apikey",
		"access_key",
		"private_key",
	}

	for _, marker := range sensitive {
		if strings.Contains(k, marker) {
			return "********"
		}
	}

	return value
}
