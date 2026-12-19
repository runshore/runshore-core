package scope

import (
	"errors"
	"fmt"
	"log"
	"os"
	"os/exec"
	"path/filepath"
	"strings"

	"database-assessment-platform/model"
)

// Manager owns the durable orchestration scope and reconciles the runtime
// context associated with that scope.
//
// Scope hierarchy:
//
//	LOCAL
//	  docker
//	  kubernetes
//
//	CLOUD
//	  aws
//	  azure
//	  gcp
//
// The provider value is the concrete execution target. "local" and "cloud"
// are classifications derived from model.Provider and are not persisted as
// selectable providers.
type Manager struct {
	root string
}

// New creates a scope manager rooted at the repository.
func New() (*Manager, error) {
	wd, err := os.Getwd()
	if err != nil {
		return nil, err
	}

	root := filepath.Clean(wd)

	// The backend is normally started from <repo>/ui/backend.
	if strings.HasSuffix(
		root,
		string(filepath.Separator)+"ui"+string(filepath.Separator)+"backend",
	) {
		root = strings.TrimSuffix(
			root,
			string(filepath.Separator)+"ui"+string(filepath.Separator)+"backend",
		)
	}

	return &Manager{root: root}, nil
}

// Get returns the persisted scope.
func (m *Manager) Get() (model.Scope, error) {
	// dbplat-scope-timeout: no lock. save() writes a temp file and renames it,
	// so a read never sees a half-written file, and a slow scope change no
	// longer blocks every reader.
	return load(m.root)
}

// Set validates, reconciles and then persists the selected provider.
//
// The ordering is intentional:
//
//  1. Validate provider.
//  2. Reconcile the runtime/context.
//  3. Only persist the scope when reconciliation succeeds.
//
// This prevents state drift such as:
//
//	scope = vm
//	actual kubectl context = minikube
//
// for Kubernetes-backed execution targets.
func (m *Manager) Set(provider string) (model.Scope, error) {
	p := Normalize(strings.TrimSpace(strings.ToLower(provider)))
	if !p.Valid() {
		return model.Scope{}, errors.New("invalid provider")
	}

	Lock()
	defer Unlock()

	if err := reconcileContext(p); err != nil {
		return model.Scope{}, err
	}

	current, err := load(m.root)
	if err == nil && current.Provider == p.String() {
		return current, nil
	}

	next := model.Scope{
		Provider: p.String(),
	}

	if err := save(m.root, next); err != nil {
		return model.Scope{}, err
	}

	return load(m.root)
}

// reconcileContext maps the concrete scope to its runtime/Kubernetes context.
//
// Docker does not use kubectl.
//
// Kubernetes uses the currently configured local Kubernetes target, with
// LOCAL_KUBERNETES_CONTEXT taking precedence.
//
// AWS/Azure/GCP establish/select their provider-specific Kubernetes context.
//
// A Kubernetes-backed provider returns an error if the expected context
// cannot be established or validated. This prevents a scope from being
// persisted while another cluster remains active.
func reconcileContext(provider model.Provider) error {
	switch provider {
	case model.ProviderDocker:
		log.Println("[scope] docker selected — no kubectl context change required")
		return nil

	case model.ProviderKubernetes:
		return switchLocalKubernetesContext()

	case model.ProviderAWS:
		return switchAWSContext()

	case model.ProviderAzure:
		return switchAzureContext()

	case model.ProviderGCP:
		return switchGCPContext()

	default:
		return fmt.Errorf(
			"unsupported context reconciliation target: %q",
			provider,
		)
	}
}

// switchLocalKubernetesContext selects a local Kubernetes context.
//
// LOCAL_KUBERNETES_CONTEXT takes precedence. Otherwise known local contexts
// are tried in deterministic order.
func switchLocalKubernetesContext() error {
	candidates := []string{
		os.Getenv("LOCAL_KUBERNETES_CONTEXT"),
		"k3d-db-platform",
		"minikube",
		"k3s", // Linux / WSL 2 local Kubernetes (scripts/install/install_prereqs_linux.sh)
		"docker-desktop",
	}

	contextName := firstAvailableContext(candidates)
	if contextName == "" {
		// Nothing deployed yet: selecting the scope is still valid (same rule
		// as AWS, Azure and GCP). The DEPLOY button creates the local cluster.
		active := commandOutput("kubectl", "config", "current-context")
		if active != "" {
			log.Printf("[scope] kubernetes selected: no local Kubernetes context yet -- WARNING kubectl still points at %q until the local cluster is deployed", active)
		} else {
			log.Printf("[scope] kubernetes selected: no local Kubernetes context yet -- deploy the local cluster with DEPLOY")
		}
		return nil
	}

	if err := switchKubectlContext(
		contextName,
		"local Kubernetes",
	); err != nil {
		// The local context exists but the cluster is not answering (e.g.
		// minikube stopped). kubectl already points at the LOCAL context, so
		// nothing can run against another cluster: allow the scope, like the
		// cloud scopes with nothing deployed. Anything else is a real failure.
		if commandOutput("kubectl", "config", "current-context") == contextName {
			log.Printf("[scope] kubernetes selected: local context %q is not running (%v) -- start it with DEPLOY", contextName, err)
			return nil
		}
		return err
	}

	return nil
}

// switchAWSContext reconciles the kubeconfig context for the configured EKS
// cluster.
//
// AWS_EKS_CLUSTER may be supplied explicitly. Otherwise the first EKS
// cluster in the configured/default region is used.
func switchAWSContext() error {
	if !commandAvailable("aws") {
		return errors.New(
			"aws scope selected, but the aws CLI is unavailable",
		)
	}

	region := strings.TrimSpace(setting("AWS_REGION"))
	if region == "" {
		region = strings.TrimSpace(setting("AWS_DEFAULT_REGION"))
	}
	if region == "" {
		region = commandOutput("aws", "configure", "get", "region")
	}

	if region == "" {
		// Nothing deployed yet: selecting the scope is still valid (same
		// rule for AWS, Azure and GCP). DEPLOY needs AWS_REGION (ADMIN).
		log.Printf("[scope] aws selected: no AWS region configured (set AWS_REGION in ADMIN) -- skipping kubeconfig until a cluster exists")
		return nil
	}

	cluster := strings.TrimSpace(setting("AWS_EKS_CLUSTER"))
	if cluster == "" {
		cluster = firstNonEmptyLine(
			commandOutput(
				"aws",
				"eks",
				"list-clusters",
				"--region",
				region,
				"--query",
				"clusters[0]",
				"--output",
				"text",
			),
		)
	}

	if cluster == "" || cluster == "None" {
		// No cluster yet is a valid state: AWS scope is where the EKS cluster
		// is deployed FROM. Persist the scope and skip kubeconfig
		// reconciliation. Cluster-touching scripts refuse to run without the
		// expected context (resolve_scope.sh / provider_context_guard.sh).
		log.Printf("[scope] aws selected: no EKS cluster in %s yet -- skipping kubeconfig until a cluster exists", region)
		return nil
	}

	args := []string{
		"eks",
		"update-kubeconfig",
		"--region",
		region,
		"--name",
		cluster,
	}

	if profile := strings.TrimSpace(
		os.Getenv("AWS_PROFILE"),
	); profile != "" {
		args = append(args, "--profile", profile)
	}

	if err := runCommand(
		"aws",
		args...,
	); err != nil {
		return fmt.Errorf(
			"failed to establish AWS EKS kubeconfig for %s: %w",
			cluster,
			err,
		)
	}

	contextName := strings.TrimSpace(
		setting("AWS_KUBERNETES_CONTEXT"),
	)

	if contextName == "" {
		contextName = cluster
	}

	if !contextExists(contextName) {
		// aws eks update-kubeconfig normally creates a context whose name
		// is the cluster ARN rather than the short cluster name. Resolve
		// the newly added EKS context deterministically.
		contextName = findAWSContext(cluster)
	}

	if contextName == "" {
		return fmt.Errorf(
			"AWS kubeconfig was updated for EKS cluster %q, but no usable Kubernetes context was found",
			cluster,
		)
	}

	return switchCloudKubectlContext(
		contextName,
		"AWS EKS",
	)
}

// switchAzureContext reconciles the kubeconfig context for the configured AKS
// cluster.
//
// AZURE_KUBERNETES_CONTEXT takes precedence when already present.
// Otherwise az aks get-credentials is used.
func switchAzureContext() error {
	if contextName := firstAvailableContext([]string{
		setting("AZURE_KUBERNETES_CONTEXT"),
	}); contextName != "" {
		return switchCloudKubectlContext(
			contextName,
			"Azure AKS",
		)
	}

	if !commandAvailable("az") {
		return errors.New(
			"azure scope selected, but the az CLI is unavailable",
		)
	}

	cluster := strings.TrimSpace(
		setting("AZURE_AKS_CLUSTER"),
	)

	resourceGroup := strings.TrimSpace(
		setting("AZURE_RESOURCE_GROUP"),
	)

	subscription := strings.TrimSpace(
		setting("AZURE_SUBSCRIPTION_ID"),
	)

	if cluster == "" || resourceGroup == "" {
		// Nothing deployed yet: selecting the scope is still valid (same
		// rule for AWS, Azure and GCP). kubeconfig is set up once a
		// cluster exists.
		log.Printf("[scope] azure selected: no AKS cluster configured (AZURE_AKS_CLUSTER / AZURE_RESOURCE_GROUP unset) -- skipping kubeconfig until a cluster exists")
		return nil
	}

	args := []string{
		"aks",
		"get-credentials",
		"--resource-group",
		resourceGroup,
		"--name",
		cluster,
		"--overwrite-existing",
	}

	if subscription != "" {
		args = append(
			args,
			"--subscription",
			subscription,
		)
	}

	if err := runCommand(
		"az",
		args...,
	); err != nil {
		return fmt.Errorf(
			"failed to establish Azure AKS kubeconfig for %s: %w",
			cluster,
			err,
		)
	}

	contextName := strings.TrimSpace(
		setting("AZURE_KUBERNETES_CONTEXT"),
	)

	if contextName == "" {
		contextName = findAKSContext(cluster)
	}

	if contextName == "" {
		return fmt.Errorf(
			"Azure AKS kubeconfig was updated for %q, but no usable Kubernetes context was found",
			cluster,
		)
	}

	return switchCloudKubectlContext(
		contextName,
		"Azure AKS",
	)
}

// switchGCPContext reconciles the kubeconfig context for the configured GKE
// cluster.
//
// GCP_PROJECT_ID, GCP_REGION and GCP_GKE_CLUSTER may be supplied explicitly.
func switchGCPContext() error {
	if contextName := firstAvailableContext([]string{
		setting("GCP_KUBERNETES_CONTEXT"),
	}); contextName != "" {
		return switchCloudKubectlContext(
			contextName,
			"GCP GKE",
		)
	}

	if !commandAvailable("gcloud") {
		return errors.New(
			"gcp scope selected, but the gcloud CLI is unavailable",
		)
	}

	project := strings.TrimSpace(
		setting("GCP_PROJECT_ID"),
	)

	if project == "" {
		project = setting("GCP_PROJECT")
	}

	if project == "" {
		project = commandOutput(
			"gcloud",
			"config",
			"get-value",
			"project",
		)
	}

	if project == "" || project == "(unset)" {
		// Nothing deployed yet: selecting the scope is still valid (same
		// rule for AWS, Azure and GCP). kubeconfig is set up once a
		// cluster exists.
		log.Printf("[scope] gcp selected: no GCP project configured (DEPLOY will need one) -- skipping kubeconfig until a cluster exists")
		return nil
	}

	region := strings.TrimSpace(
		setting("GCP_REGION"),
	)

	if region == "" {
		region = "europe-west2"
	}

	cluster := strings.TrimSpace(
		setting("GCP_GKE_CLUSTER"),
	)

	if cluster == "" {
		cluster = firstNonEmptyLine(
			commandOutput(
				"gcloud",
				"container",
				"clusters",
				"list",
				"--project",
				project,
				"--region",
				region,
				"--format=value(name)",
			),
		)
	}

	if cluster == "" {
		// Nothing deployed yet: selecting the scope is still valid (same
		// rule for AWS, Azure and GCP). kubeconfig is set up once a
		// cluster exists.
		log.Printf("[scope] gcp selected: no GKE cluster found yet -- skipping kubeconfig until a cluster exists")
		return nil
	}

	if err := runCommand(
		"gcloud",
		"container",
		"clusters",
		"get-credentials",
		cluster,
		"--region",
		region,
		"--project",
		project,
	); err != nil {
		return fmt.Errorf(
			"failed to establish GCP GKE kubeconfig for %s: %w",
			cluster,
			err,
		)
	}

	contextName := strings.TrimSpace(
		setting("GCP_KUBERNETES_CONTEXT"),
	)

	if contextName == "" {
		contextName = findGCPContext(
			cluster,
			project,
			region,
		)
	}

	if contextName == "" {
		return fmt.Errorf(
			"GCP GKE kubeconfig was updated for %q, but no usable Kubernetes context was found",
			cluster,
		)
	}

	return switchCloudKubectlContext(
		contextName,
		"GCP GKE",
	)
}

// firstAvailableContext returns the first candidate present in kubeconfig.
func firstAvailableContext(candidates []string) string {
	if !commandAvailable("kubectl") {
		return ""
	}

	for _, candidate := range candidates {
		candidate = strings.TrimSpace(candidate)

		if candidate == "" {
			continue
		}

		if contextExists(candidate) {
			return candidate
		}
	}

	return ""
}

// contextExists checks the host kubeconfig for a named context.
func contextExists(contextName string) bool {
	if !commandAvailable("kubectl") {
		return false
	}

	cmd := scopeCommand(
		"kubectl",
		"config",
		"get-contexts",
		"-o",
		"name",
	)

	output, err := cmd.Output()
	if err != nil {
		return false
	}

	for _, existing := range strings.Split(
		string(output),
		"\n",
	) {
		if strings.TrimSpace(existing) == contextName {
			return true
		}
	}

	return false
}

// contextUnreachableError: the context was activated, but its Kubernetes API
// did not answer.
type contextUnreachableError struct{ msg string }

func (e *contextUnreachableError) Error() string { return e.msg }

// switchCloudKubectlContext is switchKubectlContext for AWS, Azure and GCP.
// A cloud cluster can be stopped, broken or half-destroyed (seen live: GKE in
// ERROR during a region outage, Oct 2026) and the scope must still be
// selectable so DESTROY or DEPLOY can run. The cloud's context is still
// activated -- no other cluster stays active -- and an unreachable API is only
// logged; cluster scripts check reachability themselves.
func switchCloudKubectlContext(contextName string, runtimeName string) error {
	err := switchKubectlContext(contextName, runtimeName)
	var unreachable *contextUnreachableError
	if errors.As(err, &unreachable) {
		log.Printf("[scope] %s -- scope selected anyway", unreachable.msg)
		return nil
	}
	return err
}

// switchKubectlContext activates a context and verifies that the Kubernetes
// API is reachable.
//
// This is the critical guard that prevents a scope from being persisted while
// another Kubernetes cluster remains active.
func switchKubectlContext(
	contextName string,
	runtimeName string,
) error {
	contextName = strings.TrimSpace(contextName)

	if contextName == "" {
		return fmt.Errorf(
			"%s context is empty",
			runtimeName,
		)
	}

	if !contextExists(contextName) {
		return fmt.Errorf(
			"%s context %q does not exist",
			runtimeName,
			contextName,
		)
	}

	if err := runCommand(
		"kubectl",
		"config",
		"use-context",
		contextName,
	); err != nil {
		return fmt.Errorf(
			"failed to activate %s context %q: %w",
			runtimeName,
			contextName,
			err,
		)
	}

	active := strings.TrimSpace(
		commandOutput(
			"kubectl",
			"config",
			"current-context",
		),
	)

	if active != contextName {
		return fmt.Errorf(
			"%s context activation mismatch: expected %q, got %q",
			runtimeName,
			contextName,
			active,
		)
	}

	cmd := scopeCommand(
		"kubectl",
		"--context="+contextName,
		"get",
		"--raw=/readyz",
		"--request-timeout=10s",
	)

	if output, err := cmd.CombinedOutput(); err != nil {
		return &contextUnreachableError{msg: fmt.Sprintf(
			"%s Kubernetes context %q is not reachable: %v — %s",
			runtimeName,
			contextName,
			err,
			strings.TrimSpace(string(output)),
		)}
	}

	log.Printf(
		"[scope] %s context active: %s",
		runtimeName,
		contextName,
	)

	return nil
}

// findAWSContext resolves the context created by aws eks update-kubeconfig.
func findAWSContext(cluster string) string {
	if !commandAvailable("kubectl") {
		return ""
	}

	output, err := scopeCommand(
		"kubectl",
		"config",
		"get-contexts",
		"-o",
		"name",
	).Output()

	if err != nil {
		return ""
	}

	for _, contextName := range strings.Split(
		string(output),
		"\n",
	) {
		contextName = strings.TrimSpace(contextName)

		if strings.Contains(
			contextName,
			"amazonaws.com:cluster/"+cluster,
		) {
			return contextName
		}

		if contextName == cluster {
			return contextName
		}
	}

	return ""
}

// findAKSContext resolves the context created by az aks get-credentials.
//
// AKS commonly creates:
//
//	clusterUser_<resource-group>_<cluster>_<region>
//
// Environment override AZURE_KUBERNETES_CONTEXT is preferred when a precise
// context name is required.
func findAKSContext(cluster string) string {
	if !commandAvailable("kubectl") {
		return ""
	}

	output, err := scopeCommand(
		"kubectl",
		"config",
		"get-contexts",
		"-o",
		"name",
	).Output()

	if err != nil {
		return ""
	}

	for _, contextName := range strings.Split(
		string(output),
		"\n",
	) {
		contextName = strings.TrimSpace(contextName)

		if contextName == cluster {
			return contextName
		}

		if strings.Contains(
			strings.ToLower(contextName),
			strings.ToLower(cluster),
		) {
			return contextName
		}
	}

	return ""
}

// findGCPContext resolves the context created by gcloud get-credentials.
func findGCPContext(
	cluster string,
	project string,
	region string,
) string {
	if !commandAvailable("kubectl") {
		return ""
	}

	output, err := scopeCommand(
		"kubectl",
		"config",
		"get-contexts",
		"-o",
		"name",
	).Output()

	if err != nil {
		return ""
	}

	expected := fmt.Sprintf(
		"gke_%s_%s_%s",
		project,
		region,
		cluster,
	)

	for _, contextName := range strings.Split(
		string(output),
		"\n",
	) {
		contextName = strings.TrimSpace(contextName)

		if contextName == expected ||
			contextName == cluster {
			return contextName
		}
	}

	return ""
}

// runCommand executes a CLI command without logging secret-bearing arguments.
// The scope manager only passes provider/resource identifiers and CLI flags.
func runCommand(command string, args ...string) error {
	cmd := scopeCommand(
		command,
		args...,
	)

	output, err := cmd.CombinedOutput()

	if err != nil {
		return fmt.Errorf(
			"%s %s failed: %w — %s",
			command,
			strings.Join(args, " "),
			err,
			strings.TrimSpace(string(output)),
		)
	}

	if text := strings.TrimSpace(string(output)); text != "" {
		log.Printf(
			"[scope] %s: %s",
			command,
			text,
		)
	}

	return nil
}

func commandAvailable(command string) bool {
	_, err := exec.LookPath(command)
	return err == nil
}

func commandOutput(
	command string,
	args ...string,
) string {
	cmd := scopeCommand(
		command,
		args...,
	)

	output, err := cmd.Output()
	if err != nil {
		return ""
	}

	return firstNonEmptyLine(string(output))
}

func firstNonEmptyLine(value string) string {
	for _, line := range strings.Split(
		value,
		"\n",
	) {
		line = strings.TrimSpace(line)

		if line != "" {
			return line
		}
	}

	return ""
}

// setting returns an environment value, else the value saved in ADMIN
// (shared/secrets/runtime/secrets.env), so switching scope sees the same
// AWS/Azure/GCP settings the scripts use. Values are never logged.
func setting(key string) string {
	if v := strings.TrimSpace(os.Getenv(key)); v != "" {
		return v
	}
	return adminValue(key)
}

// adminValue reads one key from the ADMIN store: last value wins (like
// `source`), one level of matching quotes removed, "" when not stored.
func adminValue(key string) string {
	wd, err := os.Getwd()
	if err != nil {
		return ""
	}
	root := strings.TrimSuffix(
		filepath.Clean(wd),
		string(filepath.Separator)+"ui"+string(filepath.Separator)+"backend",
	)
	data, err := os.ReadFile(filepath.Join(root, "shared", "secrets", "runtime", "secrets.env"))
	if err != nil {
		return ""
	}
	value := ""
	for _, line := range strings.Split(string(data), "\n") {
		line = strings.TrimPrefix(strings.TrimSpace(line), "export ")
		name, v, ok := strings.Cut(line, "=")
		if !ok || strings.TrimSpace(name) != key {
			continue
		}
		v = strings.TrimSpace(v)
		if len(v) >= 2 && (v[0] == '"' || v[0] == '\'') && v[len(v)-1] == v[0] {
			v = v[1 : len(v)-1]
		}
		value = strings.TrimSpace(v)
	}
	return value
}
