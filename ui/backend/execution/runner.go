package execution

import (
	"bytes"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/gin-gonic/gin"
)

// ExecutionStatus represents the current state of an asynchronous execution.
type ExecutionStatus struct {
	ID         string                  `json:"id"`
	Status     string                  `json:"status"`
	Script     string                  `json:"script"`
	Output     string                  `json:"output,omitempty"`
	Error      string                  `json:"error,omitempty"`
	Log        string                  `json:"log,omitempty"`
	Reason     string                  `json:"reason,omitempty"`
	StartedAt  string                  `json:"started_at"`
	FinishedAt string                  `json:"finished_at,omitempty"`
	Duration   string                  `json:"duration,omitempty"`
	Inventory  *CloudInventoryProgress `json:"inventory,omitempty"`
}

// CloudInventoryProgress is the provider-neutral view of a live resource audit.
// It is derived from the existing provider script output; the scripts remain
// responsible for querying AWS, Azure and GCP.
type CloudInventoryProgress struct {
	Provider string                `json:"provider"`
	Status   string                `json:"status"`
	Checks   []CloudInventoryCheck `json:"checks"`
}

// CloudInventoryCheck describes one resource category in the provider audit.
type CloudInventoryCheck struct {
	Key   string `json:"key"`
	Name  string `json:"name"`
	State string `json:"state"` // pending, checking, completed, or error
	Count int    `json:"count"`
	Error string `json:"error,omitempty"`
}

// cloudInventoryDefinitions is the authoritative UI category list. These
// names mirror the section headings in the three provider scripts.
var cloudInventoryDefinitions = map[string][]CloudInventoryCheck{
	"aws": {
		{Key: "eks_clusters", Name: "EKS clusters", State: "pending"},
		{Key: "ec2_instances", Name: "EC2 instances", State: "pending"},
		{Key: "vpcs", Name: "VPCs", State: "pending"},
		{Key: "subnets", Name: "Subnets", State: "pending"},
		{Key: "security_groups", Name: "Security groups", State: "pending"},
		{Key: "network_interfaces", Name: "Network interfaces", State: "pending"},
		{Key: "load_balancers", Name: "Load balancers", State: "pending"},
		{Key: "target_groups", Name: "Target groups", State: "pending"},
		{Key: "ebs_volumes", Name: "EBS volumes", State: "pending"},
		{Key: "iam_roles", Name: "IAM roles", State: "pending"},
	},
	"azure": {
		{Key: "aks_clusters", Name: "AKS clusters", State: "pending"},
		{Key: "resource_groups", Name: "Resource groups", State: "pending"},
		{Key: "vm_scale_sets", Name: "VM scale sets", State: "pending"},
		{Key: "virtual_networks", Name: "Virtual networks", State: "pending"},
		{Key: "network_security_groups", Name: "Network security groups", State: "pending"},
		{Key: "network_interfaces", Name: "Network interfaces", State: "pending"},
		{Key: "load_balancers", Name: "Load balancers", State: "pending"},
		{Key: "public_ips", Name: "Public IP addresses", State: "pending"},
		{Key: "managed_disks", Name: "Managed disks", State: "pending"},
		{Key: "managed_identities", Name: "Managed identities", State: "pending"},
	},
	"gcp": {
		{Key: "gke_clusters", Name: "GKE clusters", State: "pending"},
		{Key: "compute_instances", Name: "Compute instances", State: "pending"},
		{Key: "vpc_networks", Name: "VPC networks", State: "pending"},
		{Key: "subnets", Name: "Subnets", State: "pending"},
		{Key: "firewall_rules", Name: "Firewall rules", State: "pending"},
		{Key: "forwarding_rules", Name: "Forwarding rules", State: "pending"},
		{Key: "persistent_disks", Name: "Persistent disks", State: "pending"},
		{Key: "static_ips", Name: "Static IP addresses", State: "pending"},
		{Key: "service_accounts", Name: "IAM service accounts", State: "pending"},
	},
}

// cloudInventorySectionKeys maps the literal section headings emitted by each
// script to the structured category key sent to React.
var cloudInventorySectionKeys = map[string]map[string]string{
	"aws": {
		"EKS CLUSTERS":       "eks_clusters",
		"EC2 INSTANCES":      "ec2_instances",
		"VPCS":               "vpcs",
		"SUBNETS":            "subnets",
		"SECURITY GROUPS":    "security_groups",
		"NETWORK INTERFACES": "network_interfaces",
		"LOAD BALANCERS":     "load_balancers",
		"TARGET GROUPS":      "target_groups",
		"EBS VOLUMES":        "ebs_volumes",
		"IAM ROLES":          "iam_roles",
	},
	"azure": {
		"AKS CLUSTERS": "aks_clusters",
		"RESOURCE GROUPS (INCLUDING AKS AUTO-MANAGED NODE RESOURCE GROUPS)": "resource_groups",
		"VM SCALE SETS":           "vm_scale_sets",
		"VIRTUAL NETWORKS":        "virtual_networks",
		"NETWORK SECURITY GROUPS": "network_security_groups",
		"NETWORK INTERFACES":      "network_interfaces",
		"LOAD BALANCERS":          "load_balancers",
		"PUBLIC IPS":              "public_ips",
		"MANAGED DISKS":           "managed_disks",
		"MANAGED IDENTITIES":      "managed_identities",
	},
	"gcp": {
		"GKE CLUSTERS":                      "gke_clusters",
		"COMPUTE INSTANCES":                 "compute_instances",
		"VPC NETWORKS":                      "vpc_networks",
		"SUBNETS":                           "subnets",
		"FIREWALL RULES":                    "firewall_rules",
		"FORWARDING RULES (LOAD BALANCERS)": "forwarding_rules",
		"PERSISTENT DISKS":                  "persistent_disks",
		"STATIC IP ADDRESSES":               "static_ips",
		"IAM SERVICE ACCOUNTS":              "service_accounts",
	},
}

// cloudInventoryProvider limits the structured progress contract to the three
// known provider inventory scripts; other executions are unaffected.
func cloudInventoryProvider(script string) string {
	normalized := filepath.ToSlash(script)
	for _, provider := range []string{"aws", "azure", "gcp"} {
		want := "platform/cloud/" + provider + "/costing/check_resource.sh"
		if normalized == want || strings.HasSuffix(normalized, "/"+want) {
			return provider
		}
	}
	return ""
}

// initialCloudInventory supplies all categories immediately when Verify starts,
// so React can display muted Pending rows before the first status poll.
func initialCloudInventory(script string) *CloudInventoryProgress {
	provider := cloudInventoryProvider(script)
	definitions, ok := cloudInventoryDefinitions[provider]
	if !ok {
		return nil
	}
	checks := append([]CloudInventoryCheck(nil), definitions...)
	return &CloudInventoryProgress{Provider: provider, Status: "pending", Checks: checks}
}

// stripInventoryANSI removes terminal colour sequences before parsing headings.
func stripInventoryANSI(value string) string {
	var out strings.Builder
	escape := false
	csi := false
	for _, r := range value {
		if escape {
			escape = false
			if r == '[' {
				csi = true
			}
			continue
		}
		if csi {
			if r >= '@' && r <= '~' {
				csi = false
			}
			continue
		}
		if r == '' {
			escape = true
			continue
		}
		out.WriteRune(r)
	}
	return out.String()
}

// countCloudInventoryFindings counts provider output rows without treating
// descriptive table headers or the script's FOUND label as resources.
func countCloudInventoryFindings(provider, key string, lines []string) int {
	joined := strings.ToUpper(strings.Join(lines, "\n"))
	if strings.Contains(joined, "OK NO ") {
		return 0
	}

	if key == "eks_clusters" || key == "aks_clusters" || key == "gke_clusters" {
		count := 0
		for _, line := range lines {
			if strings.Contains(line, "FOUND Cluster:") {
				count++
			}
		}
		return count
	}

	prefix := ""
	if provider == "aws" {
		switch key {
		case "ec2_instances":
			prefix = "i-"
		case "vpcs":
			prefix = "vpc-"
		case "subnets":
			prefix = "subnet-"
		case "security_groups":
			prefix = "sg-"
		case "network_interfaces":
			prefix = "eni-"
		case "ebs_volumes":
			prefix = "vol-"
		}
	}
	if prefix != "" {
		seen := make(map[string]struct{})
		for _, line := range lines {
			for _, field := range strings.Fields(line) {
				field = strings.Trim(field, "[](),:;\"'")
				if strings.HasPrefix(field, prefix) {
					seen[field] = struct{}{}
				}
			}
		}
		if len(seen) > 0 {
			return len(seen)
		}
	}

	count := 0
	for _, raw := range lines {
		line := strings.TrimSpace(raw)
		upper := strings.ToUpper(line)
		if line == "" || strings.HasPrefix(line, "FOUND ") ||
			strings.HasPrefix(upper, "OK NO ") || strings.HasPrefix(upper, "[ERROR]") ||
			strings.HasPrefix(upper, "INFO ") || strings.HasPrefix(upper, "NOTE ") ||
			strings.Contains(upper, "UNABLE TO QUERY") || strings.Trim(line, "-= ") == "" {
			continue
		}
		// AWS text output for IAM role names can place several scalar values
		// on one tab-delimited line. Other provider list queries return rows.
		if provider == "aws" && key == "iam_roles" && strings.Contains(line, "\t") {
			for _, value := range strings.Split(line, "\t") {
				if strings.TrimSpace(value) != "" {
					count++
				}
			}
			continue
		}
		count++
	}
	return count
}

// parseCloudInventory turns the growing execution log into category-level
// progress. A category becomes completed when the next script section starts;
// the current section remains checking until then or until execution finishes.
func parseCloudInventory(script, output, executionStatus string) *CloudInventoryProgress {
	progress := initialCloudInventory(script)
	if progress == nil {
		return nil
	}

	sectionKeys := cloudInventorySectionKeys[progress.Provider]
	indexes := make(map[string]int, len(progress.Checks))
	for i := range progress.Checks {
		indexes[progress.Checks[i].Key] = i
	}

	active := -1
	var activeLines []string
	finishActive := func() {
		if active < 0 {
			return
		}
		check := &progress.Checks[active]
		if check.State != "error" {
			check.State = "completed"
			check.Count = countCloudInventoryFindings(progress.Provider, check.Key, activeLines)
		}
		active = -1
		activeLines = nil
	}

	for _, raw := range strings.Split(output, "\n") {
		line := strings.TrimSpace(stripInventoryANSI(raw))
		upper := strings.ToUpper(line)

		if upper == "SUMMARY" {
			finishActive()
			break
		}
		if key, ok := sectionKeys[upper]; ok {
			finishActive()
			if index, exists := indexes[key]; exists {
				active = index
				activeLines = nil
				progress.Checks[active].State = "checking"
			}
			continue
		}

		if active >= 0 {
			activeLines = append(activeLines, line)
			if strings.Contains(upper, "[ERROR]") || strings.Contains(upper, "UNABLE TO QUERY") {
				progress.Checks[active].State = "error"
				progress.Checks[active].Error = line
			}
			if strings.HasPrefix(upper, "OK NO ") {
				progress.Checks[active].State = "completed"
				progress.Checks[active].Count = 0
			}
		}
	}

	if active >= 0 && executionStatus != "running" {
		if executionStatus == "error" && progress.Checks[active].State == "checking" {
			progress.Checks[active].State = "error"
			progress.Checks[active].Error = "The resource query did not complete successfully."
		} else {
			finishActive()
		}
	}

	allCompleted := true
	anyError := false
	anyFound := false
	for _, check := range progress.Checks {
		if check.State == "error" {
			anyError = true
		}
		if check.State != "completed" && check.State != "error" {
			allCompleted = false
		}
		if check.Count > 0 {
			anyFound = true
		}
	}

	switch {
	case executionStatus == "running":
		progress.Status = "running"
	case anyError || executionStatus == "error" || !allCompleted:
		progress.Status = "audit_error"
	case anyFound:
		progress.Status = "resources_found"
	default:
		progress.Status = "clean"
	}
	return progress
}

var (
	executionsMu sync.RWMutex
	executions   = make(map[string]*ExecutionStatus)
)

// deriveStatus classifies a completed execution beyond the simple
// success/error binary that exit-code alone provides.
//
// A validate/deploy script can legitimately exit 0 while explicitly
// reporting, via a "[SKIP] ..." line, that the target platform/database was
// never deployed under this scope -- see the guard pattern used by e.g.
// db-platform/postgres/deploy/kubernetes/validate.sh and the MySQL/PXC
// validator. That is not a genuine validation PASS: reporting it as
// "success" reads as "validation passed" when nothing was actually
// validated, because there was nothing there to check. This distinguishes
// that case as "skipped" and surfaces the script's own [SKIP] line as the
// human-readable reason, rather than hardcoding any specific wording here
// (different scripts skip for different reasons -- missing namespace,
// missing cluster, container not running, etc).
func deriveStatus(output []byte, runErr error) (status string, reason string) {
	if runErr != nil {
		return "error", ""
	}

	for _, line := range strings.Split(string(output), "\n") {
		trimmed := strings.TrimSpace(line)

		if strings.HasPrefix(trimmed, "[SKIP]") {
			return "skipped", strings.TrimSpace(
				strings.TrimPrefix(trimmed, "[SKIP]"),
			)
		}
	}

	return "success", ""
}

// RunScript executes a shell script synchronously from the repository root.
//
// This remains the execution path for short-running operations such as:
//
//   - deploy
//   - validate
//   - destroy
//
// Long-running assessments should use RunScriptAsync instead.
func RunScript(script string, c *gin.Context) {
	repoRoot, err := RepositoryRoot()
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"status": "error",
			"error":  err.Error(),
		})
		return
	}

	startedAt := time.Now()

	cmd := exec.Command("bash", "-c", withClusterPreflight(script)) // dbplat-cluster-preflight
	cmd.Dir = repoRoot
	cmd.Env = CredentialEnvironment(repoRoot) // ADMIN credentials reach the script: credentials_env.go

	output, runErr := cmd.CombinedOutput()
	duration := time.Since(startedAt)

	status, reason := deriveStatus(output, runErr)

	logPath, logErr := writeAuditLog(
		repoRoot,
		script,
		status,
		startedAt,
		duration,
		output,
		runErr,
	)

	if logErr != nil {
		logPath = fmt.Sprintf(
			"[audit log write failed: %s]",
			logErr.Error(),
		)
	}

	response := Response{
		Status:   status,
		Output:   strings.TrimSpace(string(output)),
		Duration: duration.String(),
	}

	if runErr != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"status": response.Status,
			"error":  runErr.Error(),
			"output": response.Output,
			"log":    logPath,
		})
		return
	}

	body := gin.H{
		"status":   response.Status,
		"output":   response.Output,
		"duration": response.Duration,
		"log":      logPath,
	}

	if reason != "" {
		body["reason"] = reason
	}

	c.JSON(http.StatusOK, body)
}

// RunScriptQuiet executes a shell script synchronously, same as RunScript,
// but WITHOUT writing a per-call audit log file to runtime/executions/.
//
// RunScript's writeAuditLog creates one new timestamped file on every
// single invocation, no exceptions -- correct and valuable for rare,
// meaningful actions (deploy/validate/destroy), but genuinely harmful
// for a route the frontend polls every few seconds (workload status).
// Same command-execution behavior as RunScript otherwise -- only the
// audit-log write is skipped.
func RunScriptQuiet(script string, c *gin.Context) {
	repoRoot, err := RepositoryRoot()
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"status": "error",
			"error":  err.Error(),
		})
		return
	}

	startedAt := time.Now()

	cmd := exec.Command("bash", "-c", script)
	cmd.Dir = repoRoot
	cmd.Env = CredentialEnvironment(repoRoot) // ADMIN credentials reach the script: credentials_env.go

	output, runErr := cmd.CombinedOutput()
	duration := time.Since(startedAt)

	status, reason := deriveStatus(output, runErr)

	response := Response{
		Status:   status,
		Output:   strings.TrimSpace(string(output)),
		Duration: duration.String(),
	}

	if runErr != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"status": response.Status,
			"error":  runErr.Error(),
			"output": response.Output,
		})
		return
	}

	body := gin.H{
		"status":   response.Status,
		"output":   response.Output,
		"duration": response.Duration,
	}

	if reason != "" {
		body["reason"] = reason
	}

	c.JSON(http.StatusOK, body)
}

// RunScriptAsync starts a long-running repository script and immediately
// returns an execution identifier.
//
// The shell process is deliberately detached from the HTTP request lifetime.
// This prevents long-running database assessments from depending on a browser,
// frontend proxy, reverse proxy, or HTTP connection remaining open for the
// complete backup/PITR/restore lifecycle.
func RunScriptAsync(script string, c *gin.Context) {
	repoRoot, err := RepositoryRoot()
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"status": "error",
			"error":  err.Error(),
		})
		return
	}

	startedAt := time.Now()

	executionID := fmt.Sprintf(
		"%s_%d",
		startedAt.Format("20060102_150405"),
		startedAt.UnixNano(),
	)

	logPath := executionLogPath(
		repoRoot,
		startedAt,
		script,
	)

	execution := &ExecutionStatus{
		ID:        executionID,
		Status:    "running",
		Script:    script,
		Log:       logPath,
		StartedAt: startedAt.Format(time.RFC3339),
		Inventory: initialCloudInventory(script),
	}

	// dbplat-single-run: the same command already running? Follow that run
	// instead of starting a second copy (double click, second tab, reload).
	executionsMu.Lock()
	if existing := runningExecutionLocked(script); existing != nil {
		executionsMu.Unlock()
		c.JSON(http.StatusAccepted, gin.H{
			"status":       "running",
			"execution_id": existing.ID,
			"log":          existing.Log,
			"joined":       true,
			"inventory":    initialCloudInventory(script),
			"message":      "Already running (started " + existing.StartedAt + ") -- following that run instead of starting a second one.",
		})
		return
	}
	executions[executionID] = execution
	executionsMu.Unlock()

	go executeAsync(
		repoRoot,
		executionID,
		script,
		startedAt,
		logPath,
	)

	c.JSON(http.StatusAccepted, gin.H{
		"status":       "running",
		"execution_id": executionID,
		"log":          logPath,
		"inventory":    initialCloudInventory(script),
		"message":      "Execution started.",
	})
}

// GetExecution returns the current state of an asynchronous execution.
func GetExecution(executionID string, c *gin.Context) {
	executionsMu.RLock()
	execution, ok := executions[executionID]

	if !ok {
		executionsMu.RUnlock()

		// Started by an earlier backend process: say so (running_jobs.go).
		if repoRoot, err := RepositoryRoot(); err == nil {
			if lost, found := lostInRestart(repoRoot, executionID, processStarted); found {
				c.JSON(http.StatusOK, lost)
				return
			}
		}

		c.JSON(http.StatusNotFound, gin.H{
			"status": "error",
			"error":  fmt.Sprintf("execution not found: %s", executionID),
		})
		return
	}

	result := *execution
	executionsMu.RUnlock()

	// While the execution is running, expose the current audit log content so
	// the UI can display live assessment progress without holding the original
	// POST request open.
	if result.Status == "running" && result.Log != "" {
		if data, err := os.ReadFile(result.Log); err == nil {
			result.Output = strings.TrimSpace(string(data))
		}
	}

	// Derive category-level inventory progress from the same live log that
	// the Activity panel already receives. Other execution types are unchanged.
	result.Inventory = parseCloudInventory(result.Script, result.Output, result.Status)

	c.JSON(http.StatusOK, result)
}

func executeAsync(
	repoRoot string,
	executionID string,
	script string,
	startedAt time.Time,
	logPath string,
) {
	if err := os.MkdirAll(filepath.Dir(logPath), 0o755); err != nil {
		finishExecution(
			executionID,
			"error",
			"",
			"",
			err,
			startedAt,
			logPath,
		)
		return
	}

	logFile, err := os.Create(logPath)
	if err != nil {
		finishExecution(
			executionID,
			"error",
			"",
			"",
			err,
			startedAt,
			logPath,
		)
		return
	}

	fmt.Fprintf(logFile, "==================================================\n")
	fmt.Fprintf(logFile, " EXECUTION AUDIT LOG\n")
	fmt.Fprintf(logFile, "==================================================\n")
	fmt.Fprintf(logFile, "Started:  %s\n", startedAt.Format(time.RFC3339))
	fmt.Fprintf(logFile, "Command:  %s\n", script)
	fmt.Fprintf(logFile, "==================================================\n\n")

	// Captured in parallel with the log file so the completed output can be
	// scanned for a "[SKIP]" line (see deriveStatus) before the completion
	// banner is written -- the log file alone isn't readable-and-final until
	// after cmd.Run() returns and the banner has already been appended to it.
	var captured bytes.Buffer

	cmd := exec.Command("bash", "-c", withClusterPreflight(script)) // dbplat-cluster-preflight
	cmd.Dir = repoRoot
	cmd.Env = CredentialEnvironment(repoRoot) // ADMIN credentials reach the script: credentials_env.go
	cmd.Stdout = io.MultiWriter(logFile, &captured)
	cmd.Stderr = io.MultiWriter(logFile, &captured)

	runErr := cmd.Run()
	finishedAt := time.Now()
	duration := finishedAt.Sub(startedAt)

	status, reason := deriveStatus(captured.Bytes(), runErr)

	// Inventory scripts use exit code 1 to mean that matching resources were
	// found. That is a completed inventory, not an execution failure.
	if cloudInventoryProvider(script) != "" && runErr != nil {
		if exitErr, ok := runErr.(*exec.ExitError); ok && exitErr.ExitCode() == 1 {
			status = "success"
			reason = "Resource inventory completed; matching resources were found."
			runErr = nil
		}
	}

	fmt.Fprintln(logFile)
	fmt.Fprintf(logFile, "==================================================\n")
	fmt.Fprintf(logFile, " EXECUTION COMPLETE\n")
	fmt.Fprintf(logFile, "==================================================\n")
	fmt.Fprintf(logFile, "Finished: %s\n", finishedAt.Format(time.RFC3339))
	fmt.Fprintf(logFile, "Duration: %s\n", duration)
	fmt.Fprintf(logFile, "Status:   %s\n", status)

	if runErr != nil {
		fmt.Fprintf(logFile, "Error:    %s\n", runErr.Error())
	}

	_ = logFile.Sync()
	_ = logFile.Close()

	output := ""

	if data, readErr := os.ReadFile(logPath); readErr == nil {
		output = strings.TrimSpace(string(data))
	}

	finishExecution(
		executionID,
		status,
		output,
		reason,
		runErr,
		startedAt,
		logPath,
	)

	// dbplat-results-ship: new test results reach Splunk / PMM / New Relic (ship_results.go)
	go ShipResults(repoRoot)
}

func finishExecution(
	executionID string,
	status string,
	output string,
	reason string,
	runErr error,
	startedAt time.Time,
	logPath string,
) {
	finishedAt := time.Now()

	executionsMu.Lock()
	defer executionsMu.Unlock()

	execution, ok := executions[executionID]
	if !ok {
		return
	}

	execution.Status = status
	execution.Output = output
	execution.Log = logPath
	execution.Reason = reason
	execution.FinishedAt = finishedAt.Format(time.RFC3339)
	execution.Duration = finishedAt.Sub(startedAt).String()

	if runErr != nil {
		execution.Error = runErr.Error()
	}
}

// writeAuditLog persists one timestamped record per synchronous execution
// under runtime/executions.
func writeAuditLog(
	repoRoot string,
	script string,
	status string,
	startedAt time.Time,
	duration time.Duration,
	output []byte,
	runErr error,
) (string, error) {
	logPath := executionLogPath(
		repoRoot,
		startedAt,
		script,
	)

	if err := os.MkdirAll(filepath.Dir(logPath), 0o755); err != nil {
		return "", err
	}

	f, err := os.Create(logPath)
	if err != nil {
		return "", err
	}
	defer f.Close()

	fmt.Fprintf(f, "==================================================\n")
	fmt.Fprintf(f, " EXECUTION AUDIT LOG\n")
	fmt.Fprintf(f, "==================================================\n")
	fmt.Fprintf(f, "Started:  %s\n", startedAt.Format(time.RFC3339))
	fmt.Fprintf(f, "Duration: %s\n", duration)
	fmt.Fprintf(f, "Status:   %s\n", status)
	fmt.Fprintf(f, "Command:  %s\n", script)

	if runErr != nil {
		fmt.Fprintf(f, "Error:    %s\n", runErr.Error())
	}

	fmt.Fprintf(f, "==================================================\n\n")

	if _, err := f.Write(output); err != nil {
		return logPath, err
	}

	fmt.Fprintln(f)

	return logPath, nil
}

func executionLogPath(
	repoRoot string,
	startedAt time.Time,
	script string,
) string {
	dir := filepath.Join(
		repoRoot,
		"runtime",
		"executions",
	)

	fileName := fmt.Sprintf(
		"%s_%s.log",
		startedAt.Format("20060102_150405"),
		sanitizeForFilename(script),
	)

	return filepath.Join(dir, fileName)
}

// sanitizeForFilename keeps execution audit filenames readable and safe.
func sanitizeForFilename(script string) string {
	s := strings.TrimSpace(script)

	if len(s) > 60 {
		s = s[:60]
	}

	replacer := strings.NewReplacer(
		"/", "_",
		" ", "_",
		".", "_",
		"\\", "_",
		":", "_",
	)

	return replacer.Replace(s)
}
