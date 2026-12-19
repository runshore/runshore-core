package routes

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// fakeOwnerRepo writes a stand-in platform/lib/cloud_owner.sh: one answer per cloud.
func fakeOwnerRepo(t *testing.T, script string) string {
	t.Helper()
	root := t.TempDir()
	dir := filepath.Join(root, "platform", "lib")
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "cloud_owner.sh"), []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	return root
}

const ownerScript = `#!/usr/bin/env bash
case "$1" in
  aws)   echo "some log line"; echo '{"cloud":"aws","tracked":true,"owned":true,"mine":false,"env":"linux-k3s","label":"Linux (Lima VM)","host":"lima-runshore-linux","claimed_at":"2026-11-25T06:00:00Z","last_action":"deploy infrastructure","last_at":"2026-11-25T06:30:00Z"}' ;;
  azure) echo '{"cloud":"azure","tracked":true,"owned":false}' ;;
  gcp)   echo "[STOP] cannot read"; exit 4 ;;
esac
`

func TestCloudOwnerReadsAllThreeClouds(t *testing.T) {
	root := fakeOwnerRepo(t, ownerScript)
	got := readCloudOwners(root)
	if len(got) != 3 || got[0].Cloud != "aws" || got[1].Cloud != "azure" || got[2].Cloud != "gcp" {
		t.Fatalf("want aws, azure, gcp in order, got %+v", got)
	}
	if !got[0].Owned || got[0].Mine || got[0].Env != "linux-k3s" || got[0].Label != "Linux (Lima VM)" {
		t.Fatalf("aws: owned by linux-k3s expected, got %+v", got[0])
	}
	if got[1].Owned || got[1].Error != "" || !got[1].Tracked {
		t.Fatalf("azure: tracked, no owner expected, got %+v", got[1])
	}
	if got[2].Error == "" {
		t.Fatalf("gcp: an error expected when the record cannot be read, got %+v", got[2])
	}
}

func TestCloudOwnerNotTracked(t *testing.T) {
	root := fakeOwnerRepo(t, `#!/usr/bin/env bash
echo "{\"cloud\":\"$1\",\"tracked\":false}"
`)
	for _, st := range readCloudOwners(root) {
		if st.Tracked || st.Owned || st.Error != "" {
			t.Fatalf("%s: not tracked expected, got %+v", st.Cloud, st)
		}
	}
}

func TestCloudOwnerSlowCloudTimesOut(t *testing.T) {
	old := cloudOwnerTimeout
	cloudOwnerTimeout = 500 * time.Millisecond
	t.Cleanup(func() { cloudOwnerTimeout = old })
	root := fakeOwnerRepo(t, `#!/usr/bin/env bash
[ "$1" = azure ] && sleep 10
echo "{\"cloud\":\"$1\",\"tracked\":true,\"owned\":false}"
`)
	start := time.Now()
	got := readCloudOwners(root)
	if d := time.Since(start); d > 4*time.Second {
		t.Fatalf("one slow cloud must not hold the others: took %s", d)
	}
	if !strings.Contains(got[1].Error, "no answer within") {
		t.Fatalf("azure: timeout error expected, got %+v", got[1])
	}
	if got[0].Error != "" || got[2].Error != "" {
		t.Fatalf("aws and gcp must still answer, got %+v / %+v", got[0], got[2])
	}
}

func TestCloudOwnerWrongCloudInAnswer(t *testing.T) {
	if _, err := parseCloudOwnerStatus("aws", []byte(`{"cloud":"gcp","tracked":false}`)); err == nil {
		t.Fatal("an answer for another cloud must be refused")
	}
	if _, err := parseCloudOwnerStatus("aws", []byte("no json here")); err == nil {
		t.Fatal("output without JSON must be refused")
	}
}

func TestCloudOwnerCache(t *testing.T) {
	root := fakeOwnerRepo(t, ownerScript)
	cloudOwnerCache.Lock()
	cloudOwnerCache.at = time.Time{}
	cloudOwnerCache.Unlock()
	t0 := time.Date(2026, 11, 25, 6, 0, 0, 0, time.UTC)
	if r := cloudOwnerReportFor(root, false, t0); r.Cached {
		t.Fatal("first read must not be cached")
	}
	if r := cloudOwnerReportFor(root, false, t0.Add(30*time.Second)); !r.Cached {
		t.Fatal("read within 60 s must come from the cache")
	}
	if r := cloudOwnerReportFor(root, true, t0.Add(31*time.Second)); r.Cached {
		t.Fatal("refresh=1 must read again")
	}
	if r := cloudOwnerReportFor(root, false, t0.Add(2*time.Minute)); r.Cached {
		t.Fatal("an old cache entry must be read again")
	}
}
