package routes

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"database-assessment-platform/execution"

	"github.com/gin-gonic/gin"
)

// Cloud ownership guard, phase 2 (read-only): which RunShore environment
// (Mac, Linux, Windows) owns each cloud deployment.
//
// GET /api/v1/cloud-owner            -> AWS, Azure and GCP, read in parallel
// GET /api/v1/cloud-owner?refresh=1  -> skip the 60 s cache
//
// Each cloud is read with "platform/lib/cloud_owner.sh <cloud> status --json",
// the same record the DEPLOY / DESTROY guard uses (runshore-owner.json next to
// the Terraform state). Reading it needs that cloud's CLI login; when it cannot
// be read the cloud reports an error and the other clouds still answer.
// Nothing is changed here. Docs: docs/design-decisions/cloud-ownership-guard.md

var cloudOwnerClouds = []string{"aws", "azure", "gcp"}

var (
	cloudOwnerTimeout  = 40 * time.Second
	cloudOwnerCacheTTL = 60 * time.Second
	cloudOwnerScript   = filepath.Join("platform", "lib", "cloud_owner.sh")
)

// cloudOwnerStatus mirrors the JSON line of "cloud_owner.sh <cloud> status --json".
type cloudOwnerStatus struct {
	Cloud      string `json:"cloud"`
	Tracked    bool   `json:"tracked"`
	Owned      bool   `json:"owned"`
	Mine       bool   `json:"mine"`
	Env        string `json:"env,omitempty"`
	Label      string `json:"label,omitempty"`
	Host       string `json:"host,omitempty"`
	ClaimedAt  string `json:"claimed_at,omitempty"`
	LastAction string `json:"last_action,omitempty"`
	LastAt     string `json:"last_at,omitempty"`
	Error      string `json:"error,omitempty"`
}

type cloudOwnerReport struct {
	Clouds    []cloudOwnerStatus `json:"clouds"`
	CheckedAt string             `json:"checked_at"`
	Cached    bool               `json:"cached"`
}

var cloudOwnerCache struct {
	sync.Mutex
	report cloudOwnerReport
	at     time.Time
}

// RegisterCloudOwner exposes GET /api/v1/cloud-owner.
func RegisterCloudOwner(r *gin.Engine) {
	r.GET("/api/v1/cloud-owner", getCloudOwner)
}

func getCloudOwner(c *gin.Context) {
	root, err := execution.RepositoryRoot()
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "repository root not found"})
		return
	}
	c.JSON(http.StatusOK, cloudOwnerReportFor(root, c.Query("refresh") == "1", time.Now()))
}

// cloudOwnerReportFor returns the cached report when it is fresh, otherwise
// reads all clouds in parallel and caches the result.
func cloudOwnerReportFor(root string, refresh bool, now time.Time) cloudOwnerReport {
	cloudOwnerCache.Lock()
	defer cloudOwnerCache.Unlock()
	if !refresh && !cloudOwnerCache.at.IsZero() && now.Sub(cloudOwnerCache.at) < cloudOwnerCacheTTL {
		r := cloudOwnerCache.report
		r.Cached = true
		return r
	}
	r := cloudOwnerReport{Clouds: readCloudOwners(root), CheckedAt: now.UTC().Format(time.RFC3339)}
	cloudOwnerCache.report, cloudOwnerCache.at = r, now
	return r
}

// readCloudOwners reads every cloud at the same time; results keep the
// AWS, Azure, GCP order.
func readCloudOwners(root string) []cloudOwnerStatus {
	out := make([]cloudOwnerStatus, len(cloudOwnerClouds))
	var wg sync.WaitGroup
	for i, cloud := range cloudOwnerClouds {
		wg.Add(1)
		go func(i int, cloud string) {
			defer wg.Done()
			out[i] = readCloudOwner(root, cloud)
		}(i, cloud)
	}
	wg.Wait()
	return out
}

func readCloudOwner(root, cloud string) cloudOwnerStatus {
	ctx, cancel := context.WithTimeout(context.Background(), cloudOwnerTimeout)
	defer cancel()
	cmd := exec.CommandContext(ctx, "bash", filepath.Join(root, cloudOwnerScript), cloud, "status", "--json")
	cmd.Dir = root
	cmd.Env = os.Environ()
	cmd.WaitDelay = time.Second // a child (aws/az/gcloud) holding the pipe must not keep us waiting
	output, err := cmd.Output()
	if ctx.Err() == context.DeadlineExceeded {
		return cloudOwnerStatus{Cloud: cloud, Tracked: true, Error: fmt.Sprintf("no answer within %s (cloud CLI slow or not logged in)", cloudOwnerTimeout)}
	}
	st, perr := parseCloudOwnerStatus(cloud, output)
	if perr != nil {
		msg := perr.Error()
		if err != nil {
			msg = "cannot read the ownership record (cloud CLI not logged in?)"
		}
		return cloudOwnerStatus{Cloud: cloud, Tracked: true, Error: msg}
	}
	return st
}

// parseCloudOwnerStatus takes the last JSON line of the script's output.
func parseCloudOwnerStatus(cloud string, output []byte) (cloudOwnerStatus, error) {
	lines := strings.Split(strings.TrimSpace(string(output)), "\n")
	for i := len(lines) - 1; i >= 0; i-- {
		l := strings.TrimSpace(lines[i])
		if !strings.HasPrefix(l, "{") {
			continue
		}
		var st cloudOwnerStatus
		if err := json.Unmarshal([]byte(l), &st); err != nil {
			return cloudOwnerStatus{}, fmt.Errorf("unreadable answer from cloud_owner.sh")
		}
		if st.Cloud != cloud {
			return cloudOwnerStatus{}, fmt.Errorf("answer for %q, expected %q", st.Cloud, cloud)
		}
		return st, nil
	}
	return cloudOwnerStatus{}, fmt.Errorf("no answer from cloud_owner.sh")
}
