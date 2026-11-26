package routes

// dbplat-conninfo-passwords: one place that says where every database's
// password lives, for every scope, so CONNECTION INFO -> Show works for all
// of them (Kubernetes family: local, AWS, Azure, GCP; and Docker).

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"

	"database-assessment-platform/execution"
)

type secretCandidate struct {
	secret string
	key    string
}

type kubernetesCredentialSource struct {
	namespace  string
	candidates []secretCandidate
}

// Kubernetes: tried in order; the first secret/key that exists wins.
var kubernetesCredentialSources = map[string]kubernetesCredentialSource{
	"postgres": {"postgres", []secretCandidate{
		{"platform-postgres-app", "password"},
	}},
	"mysql": {"mysql", []secretCandidate{
		{"internal-pxc-db", "root"},
		{"pxc-db-secrets", "root"},
	}},
	"mongodb": {"mongodb", []secretCandidate{
		{"internal-mongodb-psmdb-db-users", "MONGODB_CLUSTER_ADMIN_PASSWORD"},
		{"mongodb-psmdb-db-secrets", "MONGODB_CLUSTER_ADMIN_PASSWORD"},
		{"internal-mongodb-psmdb-db-users", "MONGODB_CLUSTER_ADMIN_PASSWORD_ESCAPED"},
	}},
	"sybase": {"sybase", []secretCandidate{
		{"platform-sybase-credentials", "password"},
	}},
}

func firstKubernetesSecret(contextName string, src kubernetesCredentialSource) (string, error) {
	var lastErr error
	for _, c := range src.candidates {
		value, err := getSecretPassword(contextName, src.namespace, c.secret, c.key)
		if err == nil && value != "" {
			return value, nil
		}
		lastErr = err
	}
	if lastErr == nil {
		lastErr = fmt.Errorf("no credential found in namespace %s", src.namespace)
	}
	return "", lastErr
}

type dockerCredentialSource struct {
	userKeys    []string // container env first, then the platform's env files
	passKeys    []string
	defaultUser string
	envFiles    []string // relative to the repository root, sourced in order
}

// Docker: the database container's own environment first (that is what the
// container was really started with), then the env files its deploy script
// sources.
var dockerCredentialSources = map[string]dockerCredentialSource{
	"postgres": {[]string{"POSTGRES_USER"}, []string{"POSTGRES_PASSWORD"}, "postgres",
		[]string{"shared/env/runtime.env"}},
	"mysql": {nil, []string{"MYSQL_ROOT_PASSWORD"}, "root",
		[]string{"shared/env/runtime.env"}},
	"mongodb": {[]string{"MONGODB_USER", "MONGO_INITDB_ROOT_USERNAME"},
		[]string{"MONGODB_PASSWORD", "MONGO_INITDB_ROOT_PASSWORD"}, "",
		[]string{"shared/env/runtime.env", "db-platform/mongodb/shared/env/mongodb.env"}},
	"sybase": {[]string{"SYBASE_USER"}, []string{"SYBASE_PASSWORD", "SA_PASSWORD"}, "sa",
		[]string{"shared/env/runtime.env"}},
}

// firstEnvValue returns the value of the first key present in a Docker
// "KEY=VALUE" environment list.
func firstEnvValue(env []string, keys []string) string {
	for _, k := range keys {
		if v := envValue(env, k); v != "" {
			return v
		}
	}
	return ""
}

// envFilesValue sources the env files (as the deploy scripts do) in a child
// shell and returns the first non-empty key. Values never reach a command line.
func envFilesValue(files []string, keys []string) string {
	root, err := execution.RepositoryRoot()
	if err != nil || len(keys) == 0 {
		return ""
	}
	args := []string{"-c", `set -a; for f in "$@"; do [ -f "$f" ] && . "$f" >/dev/null 2>&1; done
for k in $DBPLAT_KEYS; do v="${!k}"; if [ -n "$v" ]; then printf '%s' "$v"; exit 0; fi; done`, "dbplat"}
	for _, f := range files {
		args = append(args, filepath.Join(root, f))
	}
	cmd := exec.Command("bash", args...)
	cmd.Env = append(os.Environ(), "DBPLAT_KEYS="+strings.Join(keys, " "))
	out, err := cmd.Output()
	if err != nil {
		return ""
	}
	return strings.TrimRight(string(out), "\r\n")
}

func dockerDatabaseCredential(platform string, containerEnv []string) (user, password string) {
	src, ok := dockerCredentialSources[platform]
	if !ok {
		return "", ""
	}
	user = firstEnvValue(containerEnv, src.userKeys)
	if user == "" {
		user = envFilesValue(src.envFiles, src.userKeys)
	}
	if user == "" {
		user = src.defaultUser
	}
	password = firstEnvValue(containerEnv, src.passKeys)
	if password == "" {
		password = envFilesValue(src.envFiles, src.passKeys)
	}
	return user, password
}

// dbplat-conninfo-newrelic: real New Relic details for CONNECTION INFO on the
// Kubernetes family (the licence key itself is never returned).
func newRelicKubernetesDetails(contextName string) (map[string]string, string) {
	details := map[string]string{}

	// agents ready
	statuses := kubectlOutput(contextName, "get", "pods", "-n", "newrelic", "-o",
		`jsonpath={range .items[*]}{.status.containerStatuses[*].ready}{"\n"}{end}`)
	total, ready := 0, 0
	for _, line := range strings.Split(statuses, "\n") {
		line = strings.TrimSpace(line)
		if line == "" {
			continue
		}
		total++
		if !strings.Contains(line, "false") {
			ready++
		}
	}
	if total > 0 {
		details["Agents ready"] = fmt.Sprintf("%d/%d pods", ready, total)
	}

	// licence: present + region only
	webUI := "https://one.newrelic.com"
	if lic, err := getSecretPassword(contextName, "newrelic", "newrelic-license", "license"); err == nil && lic != "" {
		region := "US"
		if strings.HasPrefix(strings.ToLower(lic), "eu") {
			region = "EU"
			webUI = "https://one.eu.newrelic.com"
		}
		details["Licence"] = "set in ADMIN (value hidden)"
		details["Region"] = region
	} else {
		details["Licence"] = "not found (secret newrelic-license)"
	}
	details["Web UI"] = webUI

	// which databases send data
	registered := []string{}
	cfg := kubectlOutput(contextName, "get", "configmap", "newrelic-bundle-nrk8s-integrations-cfg",
		"-n", "newrelic", "-o", "jsonpath={.data}")
	if strings.Contains(cfg, "postgres") {
		registered = append(registered, "PostgreSQL (PostgresqlDatabaseSample)")
	}
	if strings.Contains(cfg, "mysql-config") {
		registered = append(registered, "MySQL (MysqlSample)")
	}
	if kubectlOutput(contextName, "get", "deployment", "-A", "-l",
		"app.kubernetes.io/name=mongodb-newrelic-exporter", "-o", "name") != "" {
		registered = append(registered, "MongoDB (Metric mongodb_*)")
	}
	if kubectlOutput(contextName, "get", "deployment", "newrelic-sybase-nridb",
		"-n", "newrelic", "-o", "name") != "" {
		registered = append(registered, "Sybase (SYBASE)")
	}
	if len(registered) == 0 {
		details["Registered databases"] = "none yet -- press REGISTER on a database"
	} else {
		details["Registered databases"] = strings.Join(registered, ", ")
	}

	note := "Data reaches New Relic 1-2 minutes after REGISTER. In New Relic: Query your data, " +
		"event names in brackets above."
	return details, note
}
