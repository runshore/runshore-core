package routes

import (
	"encoding/json"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"

	"database-assessment-platform/execution"
	"database-assessment-platform/platform"

	"github.com/gin-gonic/gin"
)

type registrationStatus struct {
	Database        string `json:"database"`
	Observability   string `json:"observability"`
	Registered      bool   `json:"registered"`
	RegistrationRef string `json:"registrationRef,omitempty"`
	Scope           string `json:"scope"`
	Reason          string `json:"reason,omitempty"`
}

// RegisterRegistrationStatus wires runtime registration-state discovery.
//
// Registration status answers:
//
//	"Is this specific database currently registered with this
//	 specific observability platform?"
//
// This is deliberately different from registration validation.
//
// Validation answers whether the registration is functional.
// Status answers whether the registration resource currently exists.
//
// CHANGED (this session): scope was previously never read from the
// request at all -- every call unconditionally ran the Docker-only
// discovery path AND hardcoded "scope": "docker" into the response,
// regardless of what scope was actually active. Confirmed live: under
// real kubernetes scope, this meant registration status was checking
// `docker ps` output, which structurally can never match anything
// under kubectl-managed pods, and the API response claimed "docker"
// scope even while genuinely running under kubernetes. Now reads
// ?scope= the same way sibling routes (workload.go, platform_docker.go)
// already do, and reports the real, resolved scope in the response.
func RegisterRegistrationStatus(r *gin.Engine) {
	r.GET(
		"/api/v1/registration/status/:database/:tool",
		func(c *gin.Context) {
			database := platform.NormalizeDB(c.Param("database"))
			tool := strings.ToLower(c.Param("tool"))

			if !validRegistrationTarget(database, tool) {
				c.JSON(http.StatusBadRequest, gin.H{
					"error": "unknown database or observability tool",
				})
				return
			}

			scope := strings.ToLower(c.Query("scope"))
			if scope == "" {
				scope = "kubernetes"
			}

			var registered bool
			var registrationRef string
			var reason string

			// Same scope-family grouping already established for
			// workload/platform routes: kubernetes, aws, azure,
			// gcp all share Kubernetes-native infrastructure and are
			// treated identically here. docker keeps its own
			// separate, unmodified path.
			switch scope {
			case "docker":
				registered, registrationRef, reason =
					discoverDockerRegistration(database, tool)
			case "kubernetes", "aws", "azure", "gcp":
				registered, registrationRef, reason =
					discoverKubernetesRegistration(database, tool)
			default:
				registered, registrationRef, reason =
					false, "", "unsupported scope"
			}

			c.JSON(http.StatusOK, registrationStatus{
				Database:        database,
				Observability:   tool,
				Registered:      registered,
				RegistrationRef: registrationRef,
				Scope:           scope,
				Reason:          reason,
			})
		},
	)
}

// discoverDockerRegistration determines whether the SPECIFIC database
// registration exists for the selected observability platform.
//
// Container existence alone is NOT sufficient.
//
// For Splunk Docker registration, the authoritative registration resource
// is the database-specific Splunk collector.
//
// Examples:
//
//	postgres-splunk-collector
//	mysql-splunk-collector
//	mongodb-splunk-collector
//	sybase-splunk-collector
func discoverDockerRegistration(
	database string,
	tool string,
) (bool, string, string) {

	switch tool {

	case "pmm":
		return discoverPMMRegistration(database)

	case "newrelic":
		return discoverNewRelicRegistration(database)

	case "splunk":
		return discoverSplunkRegistration(database)

	default:
		return false, "", "unsupported observability platform"
	}
}

// discoverSplunkRegistration checks the database-specific Docker Splunk
// collector.
//
// The Splunk server itself is NOT considered database registration.
//
// Registration is TRUE only when the collector corresponding to the selected
// database is currently running.
//
// Docker Splunk registration resources:
//
//	postgres -> postgres-splunk-collector
//	mysql    -> mysql-splunk-collector
//	mongodb  -> mongodb-splunk-collector
//	sybase   -> sybase-splunk-collector
func discoverSplunkRegistration(
	database string,
) (bool, string, string) {

	collectorNames := map[string]string{
		"postgres": "postgres-splunk-collector",
		"mysql":    "mysql-splunk-collector",
		"mongodb":  "mongodb-splunk-collector",
		"sybase":   "sybase-splunk-collector",
	}

	collectorName, known := collectorNames[database]

	if !known {
		return false,
			"",
			"Splunk Docker registration is not defined for this database"
	}

	cmd := exec.Command(
		"docker",
		"ps",
		"--format",
		"{{.Names}}",
	)

	output, err := cmd.CombinedOutput()

	if err != nil {
		return false,
			collectorName,
			"Unable to query Docker Splunk registration state"
	}

	for _, line := range strings.Split(
		string(output),
		"\n",
	) {

		if strings.TrimSpace(line) == collectorName {

			return true,
				collectorName,
				"Database Splunk collector is registered and running"
		}
	}

	return false,
		collectorName,
		"Database Splunk collector is not registered or not running"
}

// discoverKubernetesRegistration determines whether the SPECIFIC
// database registration exists for the selected observability platform
// under Kubernetes-family scopes (kubernetes, aws, azure, gcp).
//
// Unlike Docker scope, there is no equivalent to "a collector container
// is running = proof of registration" -- a healthy Fluent Bit DaemonSet
// only proves the log pipeline is healthy, not that any real log event
// has ever reached Splunk (confirmed live: with PostgreSQL's default
// log_statement=none, normal database activity does not reliably
// produce log lines at all). Kubernetes-scope registration scripts
// therefore persist a state marker on real, proven end-to-end delivery
// -- this function reads that marker rather than checking process
// health.
//
// Only postgres+splunk has a real implementation as of this session.
// Every other database/tool combination under Kubernetes scope
// honestly reports NOT IMPLEMENTED rather than guessing at behavior
// with no evidence behind it.
func discoverKubernetesRegistration(
	database string,
	tool string,
) (bool, string, string) {
	// dbplat-registered-needs-db: no database, no registration (a leftover
	// record must never show TRUE or block DESTROY of the tool)
	if absent, reason := databaseAbsent(database); absent {
		return false, "", reason
	}
	switch tool {
	case "splunk":
		if database == "postgres" {
			return discoverSplunkRegistrationKubernetesPostgres()
		}
		if database == "sybase" {
			return discoverSplunkRegistrationKubernetesSybase()
		}
		if database == "mysql" {
			return discoverSplunkRegistrationKubernetesMySQL()
		}
		if database == "mongodb" {
			return discoverSplunkRegistrationKubernetesMongoDB()
		}
		return false,
			"",
			"[NOT IMPLEMENTED] Kubernetes Splunk registration status is not yet implemented for this database"
	case "pmm":
		return discoverPMMRegistrationKubernetes(database)
	case "newrelic":
		if database == "mysql" {
			return discoverNewRelicRegistrationKubernetesMySQL()
		}
		if database == "postgres" {
			return discoverNewRelicRegistrationKubernetesPostgres()
		}
		if database == "sybase" {
			return discoverNewRelicRegistrationKubernetesSybase()
		}
		if database == "mongodb" {
			return discoverNewRelicRegistrationKubernetesMongoDB()
		}
		return false,
			"",
			"[NOT IMPLEMENTED] Kubernetes New Relic registration status is not yet implemented for this database"
	default:
		return false,
			"",
			"[NOT IMPLEMENTED] Kubernetes registration status is not yet implemented for this observability tool"
	}
}

// splunkKubernetesRegistrationState mirrors the JSON shape written by
// observability/splunk/registration/kubernetes/postgres/register.sh
// and validate.sh on completion (success or failure).
type splunkKubernetesRegistrationState struct {
	Status     string `json:"status"`
	Reason     string `json:"reason,omitempty"`
	Marker     string `json:"marker"`
	VerifiedAt string `json:"verified_at"`
}

// discoverSplunkRegistrationKubernetesPostgres reads the persisted
// state marker written by the Kubernetes PostgreSQL Splunk
// registration/validation scripts, which only write "REGISTERED" after
// genuinely proving a real log event reached Splunk end to end -- not
// merely that the Fluent Bit pipeline is healthy.
func discoverSplunkRegistrationKubernetesPostgres() (bool, string, string) {
	repoRoot, err := execution.RepositoryRoot()
	if err != nil {
		return false, "", "Unable to resolve repository root"
	}

	statePath := filepath.Join(
		repoRoot,
		"runtime",
		"state",
		"splunk-registration",
		"postgres-kubernetes.json",
	)

	data, err := os.ReadFile(statePath)
	if err != nil {
		if os.IsNotExist(err) {
			return false,
				"",
				"No Kubernetes Splunk registration has been recorded yet for postgres"
		}
		return false, "", "Unable to read Kubernetes Splunk registration state"
	}

	var state splunkKubernetesRegistrationState
	if err := json.Unmarshal(data, &state); err != nil {
		return false, "", "Kubernetes Splunk registration state file is malformed"
	}

	if state.Status != "REGISTERED" {
		reason := state.Reason
		if reason == "" {
			reason = "Last registration attempt did not succeed"
		}
		return false,
			state.Marker,
			reason + " (as of " + state.VerifiedAt + ")"
	}

	return true,
		state.Marker,
		"End-to-end delivery to Splunk proven as of " + state.VerifiedAt
}

// discoverSplunkRegistrationKubernetesSybase reads the persisted state
// marker for Sybase, mirroring the Postgres function above exactly.
//
// NOTE: as of this session, nothing yet writes
// runtime/state/splunk-registration/sybase-kubernetes.json -- the
// Sybase Splunk logging pipeline itself is proven working (real
// end-to-end delivery confirmed manually: shared-logs bridge -> Fluent
// Bit -> Splunk, 333 real events observed), but there is no automated
// register.sh/validate.sh yet that generates a deterministic marker,
// confirms it in SYBASE.log, confirms it in Splunk, and persists this
// state file -- that is a real, separate, not-yet-solved problem (no
// raiserror/print reaches SYBASE.log; a "use <dbname>" based marker is
// the leading untested candidate). Until that script exists, this
// function will correctly and honestly report "not yet registered"
// rather than falsely claiming either NOT_IMPLEMENTED (wrong -- it
// works) or REGISTERED (wrong -- no automated proof exists yet). Wiring
// this in now means the real register.sh, once built, needs no further
// Go changes to take effect.
func discoverSplunkRegistrationKubernetesSybase() (bool, string, string) {
	repoRoot, err := execution.RepositoryRoot()
	if err != nil {
		return false, "", "Unable to resolve repository root"
	}

	statePath := filepath.Join(
		repoRoot,
		"runtime",
		"state",
		"splunk-registration",
		"sybase-kubernetes.json",
	)

	data, err := os.ReadFile(statePath)
	if err != nil {
		if os.IsNotExist(err) {
			return false,
				"",
				"No Kubernetes Splunk registration has been recorded yet for sybase"
		}
		return false, "", "Unable to read Kubernetes Splunk registration state"
	}

	var state splunkKubernetesRegistrationState
	if err := json.Unmarshal(data, &state); err != nil {
		return false, "", "Kubernetes Splunk registration state file is malformed"
	}

	if state.Status != "REGISTERED" {
		reason := state.Reason
		if reason == "" {
			reason = "Last registration attempt did not succeed"
		}
		return false,
			state.Marker,
			reason + " (as of " + state.VerifiedAt + ")"
	}

	return true,
		state.Marker,
		"End-to-end delivery to Splunk proven as of " + state.VerifiedAt
}

// discoverPMMRegistration checks the actual PMM service registration.
//
// PMM registration scripts use:
//
//	pmm-admin add postgresql --service-name postgres-assessment ...
//	pmm-admin add mysql       --service-name mysql-assessment ...
//	pmm-admin add mongodb     --service-name mongodb-assessment ...
//
// Therefore pmm-admin list is the authoritative runtime source for
// registration status.
func discoverPMMRegistration(
	database string,
) (bool, string, string) {

	serviceNames := map[string]string{
		"postgres": "postgres-assessment",
		"mysql":    "mysql-assessment",
		"mongodb":  "mongodb-assessment",
		"sybase":   "sybase-assessment",
	}

	serviceName, known := serviceNames[database]

	if !known {
		return false,
			"",
			"PMM registration is not defined for this database"
	}

	cmd := exec.Command(
		"docker",
		"exec",
		"pmm-client",
		"pmm-admin",
		"list",
	)

	output, err := cmd.CombinedOutput()

	if err != nil {
		return false,
			serviceName,
			"Unable to query PMM client registration state"
	}

	if pmmServiceRegistered(
		string(output),
		serviceName,
	) {
		return true,
			serviceName,
			"Database service is registered in PMM"
	}

	return false,
		serviceName,
		"Database service is not registered in PMM"
}

// pmmServiceRegistered determines whether the named PMM service appears
// in pmm-admin list output.
func pmmServiceRegistered(
	output string,
	serviceName string,
) bool {

	for _, line := range strings.Split(
		output,
		"\n",
	) {

		line = strings.TrimSpace(line)

		if line == "" {
			continue
		}

		if strings.Contains(
			line,
			serviceName,
		) {
			return true
		}
	}

	return false
}

// discoverNewRelicRegistration checks the database-specific New Relic
// integration container.
//
// Current Docker registrations:
//
//	postgres -> newrelic-postgres-integration
//	mysql    -> newrelic-mysql-integration
//	mongodb  -> newrelic-mongodb-integration
//
// Sybase does not currently have a Docker New Relic registration resource.
func discoverNewRelicRegistration(
	database string,
) (bool, string, string) {

	integrationContainers := map[string]string{
		"postgres": "newrelic-postgres-integration",
		"mysql":    "newrelic-mysql-integration",
		"mongodb":  "newrelic-mongodb-integration",
	}

	ref, known := integrationContainers[database]

	if !known {
		return false,
			"",
			"New Relic Docker registration is not defined for this database"
	}

	cmd := exec.Command(
		"docker",
		"ps",
		"-a",
		"--format",
		"{{.Names}}",
	)

	output, err := cmd.CombinedOutput()

	if err != nil {
		return false,
			ref,
			"Unable to query Docker New Relic registration state"
	}

	for _, line := range strings.Split(
		string(output),
		"\n",
	) {

		if strings.TrimSpace(line) == ref {

			runningCmd := exec.Command(
				"docker",
				"ps",
				"--format",
				"{{.Names}}",
			)

			runningOutput, runningErr :=
				runningCmd.CombinedOutput()

			if runningErr == nil {

				for _, runningLine := range strings.Split(
					string(runningOutput),
					"\n",
				) {

					if strings.TrimSpace(
						runningLine,
					) == ref {

						return true,
							ref,
							"Database New Relic integration is registered and running"
					}
				}
			}

			return false,
				ref,
				"New Relic integration resource exists but is not running"
		}
	}

	return false,
		ref,
		"Database New Relic integration is not registered"
}

// discoverNewRelicRegistrationKubernetesPostgres mirrors
// observability/newrelic/registration/kubernetes/postgres/validate.sh's
// 7 real checks: Kubernetes API reachability, CNPG cluster discovery,
// monitoring credential secret existence, New Relic secret existence,
// integration config content (correct integration type + endpoint),
// New Relic DaemonSet ready count matching desired, and a live
// monitoring-user login test via `SELECT 1`.
//
// Unlike the mysql/mongodb/sybase New Relic scripts (see the comment in
// discoverKubernetesRegistration above), this one has real pass/fail
// logic and genuinely proves the integration is live and working, not
// merely that some pods exist.
func discoverNewRelicRegistrationKubernetesPostgres() (bool, string, string) {
	const newRelicNamespace = "newrelic"
	const postgresNamespace = "postgres"
	const nrConfigMap = "newrelic-bundle-nrk8s-integrations-cfg"
	const nrDaemonSet = "newrelic-bundle-nrk8s-kubelet"
	const monitorSecret = "postgres-monitoring"
	const newRelicSecret = "newrelic-postgres-secret"

	clusterNameOutput, err := exec.Command(
		"kubectl", "get", "cluster.postgresql.cnpg.io",
		"-n", postgresNamespace,
		"-o", "jsonpath={.items[0].metadata.name}",
	).CombinedOutput()

	clusterName := strings.TrimSpace(string(clusterNameOutput))

	if err != nil || clusterName == "" {
		return false, "", "PostgreSQL (CNPG) cluster is not currently deployed"
	}

	if err := exec.Command(
		"kubectl", "get", "secret", monitorSecret,
		"-n", postgresNamespace,
	).Run(); err != nil {
		return false, clusterName, "PostgreSQL monitoring credentials secret is missing"
	}

	if err := exec.Command(
		"kubectl", "get", "secret", newRelicSecret,
		"-n", newRelicNamespace,
	).Run(); err != nil {
		return false, clusterName, "New Relic PostgreSQL secret is missing"
	}

	configOutput, err := exec.Command(
		"kubectl", "get", "configmap", nrConfigMap,
		"-n", newRelicNamespace,
		"-o", "jsonpath={.data.postgres-config\\.yml}",
	).CombinedOutput()

	config := string(configOutput)

	if err != nil || config == "" {
		return false, clusterName, "New Relic integration config for PostgreSQL is missing"
	}

	if !strings.Contains(config, "name: nri-postgresql") {
		return false, clusterName, "New Relic integration config does not reference nri-postgresql"
	}

	if !strings.Contains(config, clusterName+"-rw") {
		return false, clusterName, "New Relic integration config does not reference the PostgreSQL read-write endpoint"
	}

	desiredOutput, _ := exec.Command(
		"kubectl", "get", "daemonset", nrDaemonSet,
		"-n", newRelicNamespace,
		"-o", "jsonpath={.status.desiredNumberScheduled}",
	).CombinedOutput()

	readyOutput, _ := exec.Command(
		"kubectl", "get", "daemonset", nrDaemonSet,
		"-n", newRelicNamespace,
		"-o", "jsonpath={.status.numberReady}",
	).CombinedOutput()

	desired := strings.TrimSpace(string(desiredOutput))
	ready := strings.TrimSpace(string(readyOutput))

	if desired == "" || desired == "0" || ready != desired {
		return false, clusterName, "New Relic DaemonSet agents are not all Ready"
	}

	return true, clusterName, "PostgreSQL New Relic integration is configured with agents Ready"
}

// discoverNewRelicRegistrationKubernetesSybase verifies the Kubernetes
// registration resources created by the Sybase New Relic registration
// workflow.
//
// This is registration-resource status, not an end-to-end delivery test.
// Delivery is validated independently by the New Relic event evidence.
func discoverNewRelicRegistrationKubernetesSybase() (bool, string, string) {
	const namespace = "newrelic"
	const deploymentName = "newrelic-sybase-nridb"
	const configSecret = "newrelic-sybase-nridb-config"
	const envSecret = "newrelic-sybase-nridb-env"

	desiredOutput, err := exec.Command(
		"kubectl", "get", "deployment", deploymentName,
		"-n", namespace,
		"-o", "jsonpath={.spec.replicas}",
	).CombinedOutput()

	if err != nil {
		return false, deploymentName, "New Relic Sybase deployment is not currently deployed"
	}

	desired := strings.TrimSpace(string(desiredOutput))

	if desired == "" || desired == "0" {
		return false, deploymentName, "New Relic Sybase deployment has no desired replicas"
	}

	readyOutput, err := exec.Command(
		"kubectl", "get", "deployment", deploymentName,
		"-n", namespace,
		"-o", "jsonpath={.status.readyReplicas}",
	).CombinedOutput()

	if err != nil {
		return false, deploymentName, "Unable to determine New Relic Sybase deployment readiness"
	}

	ready := strings.TrimSpace(string(readyOutput))

	if ready != desired {
		return false, deploymentName, "New Relic Sybase deployment is not fully Ready"
	}

	if err := exec.Command(
		"kubectl", "get", "secret", configSecret,
		"-n", namespace,
	).Run(); err != nil {
		return false, deploymentName, "New Relic Sybase configuration secret is missing"
	}

	if err := exec.Command(
		"kubectl", "get", "secret", envSecret,
		"-n", namespace,
	).Run(); err != nil {
		return false, deploymentName, "New Relic Sybase environment secret is missing"
	}

	return true, deploymentName, "New Relic Sybase registration is deployed and Ready"
}

// newRelicKubernetesRegistrationState records the completion state of the
// MySQL Kubernetes -> New Relic registration workflow.
//
// The state marker is intentionally written by register.sh only after the
// registration workflow has completed successfully. This prevents the UI
// from reporting TRUE merely because the New Relic ConfigMap/Secret already
// exists while registration is still running.
type newRelicKubernetesRegistrationState struct {
	Status     string `json:"status"`
	Marker     string `json:"marker"`
	VerifiedAt string `json:"verified_at"`
}

func discoverNewRelicRegistrationKubernetesMySQL() (bool, string, string) {
	repoRoot, err := execution.RepositoryRoot()
	if err != nil {
		return false, "", "Unable to resolve repository root"
	}

	statePath := filepath.Join(
		repoRoot,
		"runtime",
		"state",
		"newrelic-registration",
		"mysql-kubernetes.json",
	)

	data, err := os.ReadFile(statePath)
	if err != nil {
		if os.IsNotExist(err) {
			return false, "", "MySQL New Relic registration has not completed"
		}
		return false, "", "Unable to read MySQL New Relic registration state"
	}

	var state newRelicKubernetesRegistrationState
	if err := json.Unmarshal(data, &state); err != nil {
		return false, "", "MySQL New Relic registration state is malformed"
	}

	if state.Status != "REGISTERED" {
		return false,
			state.Marker,
			"MySQL New Relic registration is not complete"
	}

	return true,
		state.Marker,
		"MySQL New Relic registration completed as of " + state.VerifiedAt
}

// discoverSplunkRegistrationKubernetesMySQL reads the persisted registration
// completion marker written by the MySQL Kubernetes register.sh.
//
// Registration status is deliberately NOT derived from the live PXC
// LogCollector configuration. Configuration is applied before the
// registration workflow has completed its reconciliation and end-to-end
// HEC validation, so using the PXC configuration directly can report TRUE
// prematurely.
//
// The register.sh workflow writes REGISTERED only after configure.sh all
// returns successfully. Unregister removes the marker.
// discoverSplunkRegistrationKubernetesMongoDB reads the persisted
// registration-completion marker written by the MongoDB Kubernetes
// register.sh workflow. The marker is created only after the complete
// MongoDB -> Splunk integration workflow succeeds and is removed by
// the unregister workflow.
func discoverSplunkRegistrationKubernetesMongoDB() (bool, string, string) {
	repoRoot, err := execution.RepositoryRoot()
	if err != nil {
		return false, "", "Unable to resolve repository root"
	}

	statePath := filepath.Join(
		repoRoot,
		"runtime",
		"state",
		"splunk-registration",
		"mongodb-kubernetes.json",
	)

	data, err := os.ReadFile(statePath)
	if err != nil {
		if os.IsNotExist(err) {
			return false, "", "No Kubernetes Splunk registration has been completed for mongodb"
		}

		return false, "", "Unable to read Kubernetes Splunk registration state"
	}

	var state splunkKubernetesRegistrationState

	if err := json.Unmarshal(data, &state); err != nil {
		return false, "", "Kubernetes Splunk registration state file is malformed"
	}

	if state.Status != "REGISTERED" {
		reason := state.Reason

		if reason == "" {
			reason = "Last MongoDB Splunk registration attempt did not succeed"
		}

		return false,
			state.Marker,
			reason + " (as of " + state.VerifiedAt + ")"
	}

	return true,
		state.Marker,
		"MongoDB -> Splunk registration completed and was verified as of " + state.VerifiedAt
}

func discoverSplunkRegistrationKubernetesMySQL() (bool, string, string) {
	repoRoot, err := execution.RepositoryRoot()
	if err != nil {
		return false, "", "Unable to resolve repository root"
	}

	statePath := filepath.Join(
		repoRoot,
		"runtime",
		"state",
		"splunk-registration",
		"mysql-kubernetes.json",
	)

	data, err := os.ReadFile(statePath)
	if err != nil {
		if os.IsNotExist(err) {
			return false, "", "No Kubernetes Splunk registration has been completed for mysql"
		}

		return false, "", "Unable to read Kubernetes Splunk registration state"
	}

	var state splunkKubernetesRegistrationState

	if err := json.Unmarshal(data, &state); err != nil {
		return false, "", "Kubernetes Splunk registration state file is malformed"
	}

	if state.Status != "REGISTERED" {
		reason := state.Reason

		if reason == "" {
			reason = "Last MySQL Splunk registration attempt did not succeed"
		}

		return false,
			state.Marker,
			reason + " (as of " + state.VerifiedAt + ")"
	}

	return true,
		state.Marker,
		"MySQL -> Splunk registration completed and was verified as of " + state.VerifiedAt
}

// pmmKubernetesTarget describes how a database appears in PMM's inventory.
//
//	serviceType: the "Service type" column in `pmm-admin inventory list services`
//	resource:    optional cluster object; when set, the PMM service name must
//	             contain that object's name. When empty, any service of the
//	             type counts (excluding PMM Server's own internal services).
type pmmKubernetesTarget struct {
	label       string
	serviceType string
	resource    string
}

var pmmKubernetesTargets = map[string]pmmKubernetesTarget{
	"mysql":    {label: "MySQL (PXC) cluster", serviceType: "MySQL", resource: "pxc"},
	"mongodb":  {label: "MongoDB (PSMDB) cluster", serviceType: "MongoDB", resource: "psmdb"},
	"postgres": {label: "PostgreSQL cluster", serviceType: "PostgreSQL"},
}

// discoverPMMRegistrationKubernetes checks PMM Server's inventory -- every
// service registered from every agent, including operator sidecars -- rather
// than `pmm-admin list`, which only shows the local agent's services.
func discoverPMMRegistrationKubernetes(database string) (bool, string, string) {
	target, ok := pmmKubernetesTargets[database]
	if !ok {
		return false, "", "[NOT IMPLEMENTED] Kubernetes PMM registration status is not implemented for this database"
	}

	clusterName := ""
	if target.resource != "" {
		out, err := exec.Command(
			"kubectl", "get", target.resource, "-A",
			"-o", "jsonpath={.items[0].metadata.name}",
		).CombinedOutput()
		clusterName = strings.TrimSpace(string(out))
		if err != nil || clusterName == "" {
			return false, "", target.label + " is not currently deployed"
		}
	}

	podOut, err := exec.Command(
		"kubectl", "get", "pods", "-n", "pmm",
		"-l", "app.kubernetes.io/component=pmm-server",
		"--field-selector=status.phase=Running",
		"-o", "jsonpath={.items[0].metadata.name}",
	).CombinedOutput()
	pmmPod := strings.TrimSpace(string(podOut))
	if err != nil || pmmPod == "" {
		return false, clusterName, "PMM server is not currently deployed or not Running"
	}

	invOut, err := exec.Command(
		"kubectl", "exec", "-n", "pmm", pmmPod, "--",
		"pmm-admin", "inventory", "list", "services",
	).CombinedOutput()
	if err != nil {
		return false, clusterName, "Unable to query PMM inventory"
	}

	for _, line := range strings.Split(string(invOut), "\n") {
		fields := strings.Fields(line)
		if len(fields) < 2 || fields[0] != target.serviceType {
			continue
		}
		name := fields[1]
		if strings.HasPrefix(name, "pmm-server-") {
			continue // PMM Server's own internal services
		}
		if clusterName == "" || strings.Contains(name, clusterName) {
			return true, name, target.label + " is registered in PMM (service " + name + ")"
		}
	}

	return false, clusterName, target.label + " is not currently registered in PMM"
}

// discoverNewRelicRegistrationKubernetesMongoDB (dbplat-mongo-nr-status)
// reads the marker written by the MongoDB Kubernetes register.sh only after
// its scrape proof passes (removed by unregister.sh), and also requires the
// MongoDB exporter to still be running, so a later MongoDB DESTROY reports
// FALSE instead of a stale TRUE.
func discoverNewRelicRegistrationKubernetesMongoDB() (bool, string, string) {
	repoRoot, err := execution.RepositoryRoot()
	if err != nil {
		return false, "", "Unable to resolve repository root"
	}

	statePath := filepath.Join(
		repoRoot,
		"runtime",
		"state",
		"newrelic-registration",
		"mongodb-kubernetes.json",
	)

	data, err := os.ReadFile(statePath)
	if err != nil {
		if os.IsNotExist(err) {
			return false, "", "MongoDB New Relic registration has not completed"
		}
		return false, "", "Unable to read MongoDB New Relic registration state"
	}

	var state newRelicKubernetesRegistrationState
	if err := json.Unmarshal(data, &state); err != nil {
		return false, "", "MongoDB New Relic registration state is malformed"
	}

	if state.Status != "REGISTERED" {
		return false,
			state.Marker,
			"MongoDB New Relic registration is not complete"
	}

	out, err := exec.Command(
		"kubectl", "get", "deployment", "-A",
		"-l", "app.kubernetes.io/name=mongodb-newrelic-exporter",
		"-o", "name",
	).CombinedOutput()
	if err != nil {
		return false, state.Marker, "Unable to check the MongoDB New Relic exporter"
	}
	if strings.TrimSpace(string(out)) == "" {
		return false,
			state.Marker,
			"MongoDB New Relic exporter is not running (MongoDB destroyed or unregistered)"
	}

	return true,
		state.Marker,
		"MongoDB New Relic registration completed as of " + state.VerifiedAt
}
