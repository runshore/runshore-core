package routes

// admin_splunk_docker.go -- "Running Splunk" licence status for a Splunk
// running in Docker (the Kubernetes check is in admin_credentials.go).
// The admin password reaches docker exec through the environment only --
// never a command-line argument -- and is never returned.

import (
	"context"
	"encoding/json"
	"os"
	"os/exec"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
)

// pickSplunkContainer returns the Splunk Enterprise container name from
// `docker ps --format '{{.Names}}\t{{.Image}}'` output. Forwarders are ignored.
func pickSplunkContainer(ps string) string {
	for _, line := range strings.Split(ps, "\n") {
		f := strings.Split(strings.TrimSpace(line), "\t")
		if len(f) < 2 {
			continue
		}
		name, image := strings.ToLower(f[0]), strings.ToLower(f[1])
		if strings.Contains(image, "forwarder") || strings.Contains(name, "forwarder") {
			continue
		}
		if strings.Contains(image, "splunk/splunk") || strings.Contains(name, "splunk") {
			return f[0]
		}
	}
	return ""
}

type splunkLicenseView struct {
	Label          string `json:"label"`
	Type           string `json:"type"`
	ExpiresAt      string `json:"expires_at,omitempty"`
	DaysRemaining  *int   `json:"days_remaining,omitempty"`
	IsTrialLicense bool   `json:"is_trial_license"`
}

// parseSplunkLicenses reads Splunk's /services/licenser/licenses JSON.
func parseSplunkLicenses(data []byte, now time.Time) ([]splunkLicenseView, bool) {
	var parsed struct {
		Entry []struct {
			Content struct {
				Label          string `json:"label"`
				ExpirationTime int64  `json:"expiration_time"`
				Type           string `json:"type"`
			} `json:"content"`
		} `json:"entry"`
	}
	if err := json.Unmarshal(data, &parsed); err != nil || len(parsed.Entry) == 0 {
		return nil, false
	}
	var out []splunkLicenseView
	for _, e := range parsed.Entry {
		v := splunkLicenseView{Label: e.Content.Label, Type: e.Content.Type}
		if e.Content.ExpirationTime > 0 {
			exp := time.Unix(e.Content.ExpirationTime, 0)
			v.ExpiresAt = exp.Format("2006-01-02")
			d := int(exp.Sub(now).Hours() / 24)
			v.DaysRemaining = &d
		}
		l := strings.ToLower(e.Content.Label)
		v.IsTrialLicense = strings.Contains(l, "trial") || strings.Contains(l, "free")
		out = append(out, v)
	}
	return out, true
}

func dockerOut(ctx context.Context, env []string, args ...string) ([]byte, error) {
	cmd := exec.CommandContext(ctx, "docker", args...)
	if env != nil {
		cmd.Env = append(os.Environ(), env...)
	}
	return cmd.Output()
}

func dockerSplunkPassword(ctx context.Context, container string) string {
	if out, err := dockerOut(ctx, nil, "inspect", "-f", "{{range .Config.Env}}{{println .}}{{end}}", container); err == nil {
		for _, l := range strings.Split(string(out), "\n") {
			if strings.HasPrefix(l, "SPLUNK_PASSWORD=") {
				return strings.TrimPrefix(l, "SPLUNK_PASSWORD=")
			}
		}
	}
	if path, err := secretsEnvPath(); err == nil {
		if vals, err := readSecretsEnv(path); err == nil {
			return strings.Trim(vals["SPLUNK_ADMIN_PASSWORD"], `"'`)
		}
	}
	return ""
}

// dockerSplunkLicenseStatus: found=false when no Splunk container is running.
func dockerSplunkLicenseStatus() (gin.H, bool) {
	if _, err := exec.LookPath("docker"); err != nil {
		return nil, false
	}
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	ps, err := dockerOut(ctx, nil, "ps", "--format", "{{.Names}}\t{{.Image}}")
	if err != nil {
		return nil, false
	}
	name := pickSplunkContainer(string(ps))
	if name == "" {
		return nil, false
	}
	pw := dockerSplunkPassword(ctx, name)
	if pw == "" {
		return gin.H{"available": false, "reason": "running in Docker; no admin password known to check the licence"}, true
	}
	out, err := dockerOut(ctx, []string{"SPW=" + pw}, "exec", "-e", "SPW", name, "sh", "-c",
		`curl -sk -u "admin:${SPW}" "https://127.0.0.1:8089/services/licenser/licenses?output_mode=json"`)
	if err != nil {
		return gin.H{"available": false, "reason": "running in Docker; did not answer the licence check"}, true
	}
	lic, ok := parseSplunkLicenses(out, time.Now())
	if !ok {
		return gin.H{"available": false, "reason": "running in Docker; licence details could not be read"}, true
	}
	return gin.H{"available": true, "source": "docker", "licenses": lic}, true
}
