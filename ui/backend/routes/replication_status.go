package routes

import (
	"net/http"
	"os/exec"
	"strconv"
	"strings"

	"github.com/gin-gonic/gin"
)

type replicationStatus struct {
	Database string `json:"database"`
	Active   bool   `json:"active"`
	Detail   string `json:"detail"`
}

// RegisterReplicationStatus wires a live check for whether replication
// is currently active for a given database, under Kubernetes scope.
//
// Deliberately built per-database rather than one generic check --
// confirmed live that each database's replication mechanism is
// genuinely different, not just a naming difference:
//
//   - MySQL: a separate standalone pod ("mysql-async-replica-0"),
//     bolted on via db-platform/mysql/replication/kubernetes/
//     run_replication.sh. Absence of this pod means no replica exists.
//   - Postgres: CNPG's NATIVE multi-instance replication -- a pod
//     labeled role=replica living INSIDE the same cluster as the
//     primary (cnpg.io/cluster=<name>,role=replica), not a separate
//     resource at all. Confirmed by reading
//     db-platform/postgres/replication/kubernetes/run_replication.sh's
//     own get_primary_pod()/get_replica_pod() functions.
//   - MongoDB: ALREADY a replica set by default via PSMDB -- there is
//     no separate "deploy a replica" action for it (and none should
//     be built; that would misrepresent its architecture). "Active"
//     here means the existing rs0 members are genuinely healthy,
//     mirroring db-platform/mongodb/deploy/kubernetes/validate.sh's
//     own proven STEP 3/4 checks (PSMDB CR exists + Ready member
//     count), not a new invented mechanism.
func RegisterReplicationStatus(r *gin.Engine) {
	r.GET("/api/v1/platforms/kubernetes/replication/status/:platform", func(c *gin.Context) {
		platform := strings.ToLower(c.Param("platform"))

		var status replicationStatus
		status.Database = platform

		switch platform {
		case "mysql":
			status.Active, status.Detail = discoverMySQLReplicationStatus()
		case "postgres", "postgresql":
			status.Database = "postgres"
			status.Active, status.Detail = discoverPostgresReplicationStatus()
		case "mongodb":
			status.Active, status.Detail = discoverMongoDBReplicationStatus()
		default:
			status.Active = false
			status.Detail = "Replication status is not defined for this database"
		}

		c.JSON(http.StatusOK, status)
	})
}

// discoverMySQLReplicationStatus checks for the standalone async
// replica pod run_replication.sh creates. REPLICA_NAME confirmed
// directly from that script's own source: "mysql-async-replica".
func discoverMySQLReplicationStatus() (bool, string) {
	const namespace = "mysql"
	const replicaName = "mysql-async-replica"

	output, err := exec.Command(
		"kubectl", "get", "pods",
		"-n", namespace,
		"-l", "app="+replicaName,
		"--field-selector=status.phase=Running",
		"-o", "name",
	).CombinedOutput()

	podName := ""
	if err == nil {
		for _, line := range strings.Split(string(output), "\n") {
			line = strings.TrimSpace(line)
			if strings.Contains(line, replicaName) {
				podName = strings.TrimPrefix(line, "pod/")
				break
			}
		}
	}

	// Fallback: the pod may not carry an app= label matching exactly
	// this value (unconfirmed) -- also try a plain name-based match,
	// same safety-net pattern already proven necessary for Splunk's
	// pod discovery earlier this session.
	if podName == "" {
		fallbackOutput, fallbackErr := exec.Command(
			"kubectl", "get", "pods",
			"-n", namespace,
			"--field-selector=status.phase=Running",
			"-o", "name",
		).CombinedOutput()

		if fallbackErr == nil {
			for _, line := range strings.Split(string(fallbackOutput), "\n") {
				line = strings.TrimSpace(line)
				if strings.Contains(line, replicaName) {
					podName = strings.TrimPrefix(line, "pod/")
					break
				}
			}
		}
	}

	if podName == "" {
		return false, "No running " + replicaName + " pod found"
	}

	return true, podName + " is Running"
}

// discoverPostgresReplicationStatus checks for a pod with
// role=replica inside the CNPG cluster -- confirmed directly from
// run_replication.sh's own get_replica_pod() function, which uses
// this exact label selector.
func discoverPostgresReplicationStatus() (bool, string) {
	const namespace = "postgres"

	clusterNameOutput, err := exec.Command(
		"kubectl", "get", "cluster.postgresql.cnpg.io",
		"-n", namespace,
		"-o", "jsonpath={.items[0].metadata.name}",
	).CombinedOutput()

	clusterName := strings.TrimSpace(string(clusterNameOutput))
	if err != nil || clusterName == "" {
		return false, "PostgreSQL (CNPG) cluster is not currently deployed"
	}

	replicaOutput, err := exec.Command(
		"kubectl", "get", "pods",
		"-n", namespace,
		"-l", "cnpg.io/cluster="+clusterName+",role=replica",
		"--field-selector=status.phase=Running",
		"-o", "jsonpath={.items[0].metadata.name}",
	).CombinedOutput()

	replicaPod := strings.TrimSpace(string(replicaOutput))
	if err != nil || replicaPod == "" {
		return false, "No Running replica instance found for cluster " + clusterName
	}

	return true, replicaPod + " is Running"
}

// discoverMongoDBReplicationStatus mirrors validate.sh's own STEP 3/4
// checks exactly: PSMDB CR exists, and count how many
// app.kubernetes.io/component=mongod pods are Ready. MongoDB is
// ALWAYS a replica set once deployed (PSMDB's default topology,
// MONGODB_REPLICA_SIZE=3) -- "active" here means genuinely healthy
// multi-member replication (2+ Ready members), not merely "deployed",
// since a single surviving member during a rollout is not proof
// replication is currently working.
func discoverMongoDBReplicationStatus() (bool, string) {
	const namespace = "mongodb"

	psmdbNameOutput, err := exec.Command(
		"kubectl", "get", "psmdb",
		"-n", namespace,
		"-o", "jsonpath={.items[0].metadata.name}",
	).CombinedOutput()

	psmdbName := strings.TrimSpace(string(psmdbNameOutput))
	if err != nil || psmdbName == "" {
		return false, "MongoDB (PSMDB) cluster is not currently deployed"
	}

	readyOutput, err := exec.Command(
		"kubectl", "get", "pods",
		"-n", namespace,
		"-l", "app.kubernetes.io/component=mongod",
		"-o", "jsonpath={range .items[*]}{.status.conditions[?(@.type==\"Ready\")].status}{\"\\n\"}{end}",
	).CombinedOutput()

	if err != nil {
		return false, "Unable to query MongoDB member pods"
	}

	readyCount := 0
	for _, line := range strings.Split(string(readyOutput), "\n") {
		if strings.TrimSpace(line) == "True" {
			readyCount++
		}
	}

	if readyCount < 2 {
		return false, "Only " + strconv.Itoa(readyCount) + " Ready member(s) -- replication requires 2+"
	}

	return true, strconv.Itoa(readyCount) + " Ready members in replica set " + psmdbName
}
