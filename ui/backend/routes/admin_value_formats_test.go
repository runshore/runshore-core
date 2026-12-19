package routes

import (
	"strconv"
	"testing"
	"time"
)

func TestAdminValueFormats(t *testing.T) {
	cases := []struct {
		key, value string
		want       bool
	}{
		{"POSTGRES_GCP_BACKUP_BUCKET", "ds", false},
		{"POSTGRES_GCP_BACKUP_BUCKET", "gs://my-bucket", false},
		{"POSTGRES_GCP_BACKUP_BUCKET", "My_Bucket", false},
		{"POSTGRES_GCP_BACKUP_BUCKET", "postgres-db-backups-database-assessment-platform-1786705586", true},
		{"POSTGRES_AZURE_STORAGE_ACCOUNT", "My-Account", false},
		{"POSTGRES_AZURE_STORAGE_ACCOUNT", "dbbackups01", true},
		{"AWS_REGION", "London", false},
		{"AWS_REGION", "ap-south-1\teu-west-2", false},
		{"AWS_REGION", "eu-west-2", true},
		{"AWS_REGION", "us-gov-west-1", true},
		{"GCP_PROJECT", "My Project", false},
		{"GCP_PROJECT", "database-assessment-platform", true},
		{"GCP_PROJECT", "nice-argon-424916-c2", true},
	}
	for _, c := range cases {
		ok, reason := validateSingle(c.key, c.value)
		if ok != c.want {
			t.Errorf("%s=%q: got ok=%v (%s), want %v", c.key, c.value, ok, reason, c.want)
		}
	}
	if ok, _ := validateSingle("PMM_SERVER_TOKEN", "glsa_0123456789abcdef"); !ok {
		t.Error("keys without a format rule must keep their old checks")
	}
}

func TestPickSplunkContainer(t *testing.T) {
	ps := "pmm-server\tpercona/pmm-server:3\nsplunk-uf\tsplunk/universalforwarder:9\nsplunk\tsplunk/splunk:10.2.0\n"
	if got := pickSplunkContainer(ps); got != "splunk" {
		t.Fatalf("got %q, want splunk (forwarder must be ignored)", got)
	}
	if got := pickSplunkContainer("pmm-server\tpercona/pmm-server:3\n"); got != "" {
		t.Fatalf("no Splunk running, got %q", got)
	}
}

func TestParseSplunkLicenses(t *testing.T) {
	now := time.Date(2026, 10, 10, 12, 0, 0, 0, time.UTC)
	exp := now.Add(20 * 24 * time.Hour).Unix()
	body := `{"entry":[{"content":{"label":"Splunk Enterprise Trial","type":"enterprise","expiration_time":` +
		strconv.FormatInt(exp, 10) + `}}]}`
	lic, ok := parseSplunkLicenses([]byte(body), now)
	if !ok || len(lic) != 1 || !lic[0].IsTrialLicense || lic[0].DaysRemaining == nil || *lic[0].DaysRemaining != 20 {
		t.Fatalf("parsed %+v ok=%v", lic, ok)
	}
	if _, ok := parseSplunkLicenses([]byte("<html>"), now); ok {
		t.Fatal("garbage must not parse")
	}
}
