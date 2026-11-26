package ai

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func evidenceTestRoot(t *testing.T) string {
	t.Helper()
	root := filepath.Join(t.TempDir(), "runtime", "evidence")
	if err := os.MkdirAll(root, 0o700); err != nil {
		t.Fatal(err)
	}
	t.Setenv("RUNSHORE_EVIDENCE_DIR", root)
	return root
}

func writeEvidenceTestFile(t *testing.T, root, name, body string, modified time.Time) {
	t.Helper()
	path := filepath.Join(root, filepath.FromSlash(name))
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(body), 0o600); err != nil {
		t.Fatal(err)
	}
	if !modified.IsZero() {
		if err := os.Chtimes(path, modified, modified); err != nil {
			t.Fatal(err)
		}
	}
}

func canonicalEvidenceTestPath(t *testing.T, path string) string {
	t.Helper()
	resolved, err := filepath.EvalSymlinks(path)
	if err != nil {
		t.Fatal(err)
	}
	return resolved
}

func TestResolveEvidenceRootUsesConfiguredPath(t *testing.T) {
	root := evidenceTestRoot(t)
	got, err := resolveEvidenceRoot()
	if err != nil {
		t.Fatal(err)
	}
	if got != canonicalEvidenceTestPath(t, root) {
		t.Fatalf("root = %q, want %q", got, root)
	}
}

func TestResolveEvidenceRootWalksUpFromWorkingDirectory(t *testing.T) {
	root := filepath.Join(t.TempDir(), "runtime", "evidence")
	work := filepath.Join(filepath.Dir(root), "nested", "backend")
	if err := os.MkdirAll(root, 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(work, 0o700); err != nil {
		t.Fatal(err)
	}
	t.Setenv("RUNSHORE_EVIDENCE_DIR", "")
	original, err := os.Getwd()
	if err != nil {
		t.Fatal(err)
	}
	if err := os.Chdir(work); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.Chdir(original) })
	got, err := resolveEvidenceRoot()
	if err != nil {
		t.Fatal(err)
	}
	if got != canonicalEvidenceTestPath(t, root) {
		t.Fatalf("root = %q, want %q", got, root)
	}
}

func TestListEvidenceNewestFirstFilterDepthAndLimit(t *testing.T) {
	root := evidenceTestRoot(t)
	base := time.Date(2026, 10, 31, 12, 0, 0, 0, time.UTC)
	writeEvidenceTestFile(t, root, "older-postgres.log", "old", base)
	writeEvidenceTestFile(t, root, "newer-postgres.log", "new", base.Add(time.Minute))
	writeEvidenceTestFile(t, root, "a/b/c/deep.txt", "depth three", base.Add(2*time.Minute))
	writeEvidenceTestFile(t, root, "a/b/c/d/e/too-deep.txt", "too deep", base.Add(3*time.Minute))
	for i := 0; i < maxEvidenceEntries+5; i++ {
		name := filepath.Join("bulk", strings.Repeat("f", 3)+string(rune('a'+i%26))+time.Unix(int64(i), 0).Format("150405")+".log")
		writeEvidenceTestFile(t, root, name, "entry", base.Add(time.Duration(i+10)*time.Minute))
	}

	files, total, err := listEvidenceFiles(root, "postgres")
	if err != nil {
		t.Fatal(err)
	}
	if total != 2 || len(files) != 2 {
		t.Fatalf("filtered total/files = %d/%d, want 2/2", total, len(files))
	}
	if files[0].Path != "newer-postgres.log" {
		t.Fatalf("newest file = %q", files[0].Path)
	}
	files, total, err = listEvidenceFiles(root, "")
	if err != nil {
		t.Fatal(err)
	}
	if total <= maxEvidenceEntries || len(files) != maxEvidenceEntries {
		t.Fatalf("total/files = %d/%d, want total > %d and returned %d", total, len(files), maxEvidenceEntries, maxEvidenceEntries)
	}
	for _, item := range files {
		if item.Path == "a/b/c/d/e/too-deep.txt" {
			t.Fatal("file deeper than the configured depth was listed")
		}
	}
}

func TestReadEvidenceScrubsWholeFileAndReturnsOffsets(t *testing.T) {
	root := evidenceTestRoot(t)
	body := strings.Repeat("x\n", 12010) + "password=do-not-leak\n" + strings.Repeat("y\n", 100)
	writeEvidenceTestFile(t, root, "postgres/failover.log", body, time.Time{})

	first, err := readEvidenceFile(root, "postgres/failover.log", 0)
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(first.Content, "do-not-leak") {
		t.Fatal("credential leaked in first chunk")
	}
	if first.EOF || first.NextOffset <= 0 {
		t.Fatalf("first chunk should provide a continuation offset: %+v", first)
	}
	second, err := readEvidenceFile(root, "postgres/failover.log", first.NextOffset)
	if err != nil {
		t.Fatal(err)
	}
	if !second.EOF || second.NextOffset != 0 {
		t.Fatalf("second chunk should finish the file: %+v", second)
	}
	if strings.Contains(second.Content, "do-not-leak") || (!strings.Contains(first.Content, "[REDACTED]") && !strings.Contains(second.Content, "[REDACTED]")) {
		t.Fatal("credential was not scrubbed before chunking")
	}
	if first.TotalChars != second.TotalChars {
		t.Fatalf("total chars changed between chunks: %d / %d", first.TotalChars, second.TotalChars)
	}
}

func TestReadEvidenceAllowsSymlinkWithinEvidenceRoot(t *testing.T) {
	root := evidenceTestRoot(t)
	writeEvidenceTestFile(t, root, "real/incident.txt", "inside evidence root", time.Time{})
	if err := os.Symlink(filepath.Join(root, "real", "incident.txt"), filepath.Join(root, "linked.txt")); err != nil {
		t.Skipf("symlink test unavailable: %v", err)
	}
	data, err := readEvidenceFile(root, "linked.txt", 0)
	if err != nil {
		t.Fatal(err)
	}
	if data.Path != "real/incident.txt" || data.Content != "inside evidence root" {
		t.Fatalf("resolved symlink result = %+v", data)
	}
}

func TestReadEvidenceRejectsTraversalAbsoluteAndEscapingSymlink(t *testing.T) {
	root := evidenceTestRoot(t)
	outside := filepath.Join(t.TempDir(), "outside.txt")
	if err := os.WriteFile(outside, []byte("outside"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(outside, filepath.Join(root, "escape.txt")); err != nil {
		t.Skipf("symlink test unavailable: %v", err)
	}
	for _, path := range []string{"../outside.txt", "/etc/passwd", `..\\outside.txt`, "escape.txt"} {
		if _, err := readEvidenceFile(root, path, 0); err == nil {
			t.Errorf("readEvidenceFile(%q) unexpectedly succeeded", path)
		}
	}
}

func TestReadEvidenceResultRemainsWithinToolByteLimit(t *testing.T) {
	root := evidenceTestRoot(t)
	writeEvidenceTestFile(t, root, "unicode.log", strings.Repeat("😀", 30000), time.Time{})
	d := &dispatcher{now: time.Now}
	body, isErr, _ := d.execute(context.Background(), "read_evidence", json.RawMessage(`{"source_id":"configured-evidence","path":"unicode.log"}`), "kubernetes")
	if isErr {
		t.Fatalf("read_evidence failed: %s", body)
	}
	if len(body) >= maxToolResultBytes || strings.Contains(body, `"data_omitted":true`) {
		t.Fatalf("evidence result exceeded tool byte limit (%d bytes)", len(body))
	}
	if !strings.Contains(body, `"next_offset"`) {
		t.Fatalf("large unicode file did not return a continuation offset: %s", body[:300])
	}
}

func TestReadEvidenceRejectsBinaryOversizeAndBadOffset(t *testing.T) {
	root := evidenceTestRoot(t)
	if err := os.WriteFile(filepath.Join(root, "binary.dat"), []byte{'a', 0, 'b'}, 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "large.log"), make([]byte, maxEvidenceFileBytes+1), 0o600); err != nil {
		t.Fatal(err)
	}
	writeEvidenceTestFile(t, root, "small.log", "short", time.Time{})
	cases := []struct {
		path   string
		offset int64
	}{
		{path: "binary.dat"},
		{path: "large.log"},
		{path: "small.log", offset: -1},
		{path: "small.log", offset: 99},
		{path: "a/b/c/d/file.log"},
	}
	for _, tc := range cases {
		if _, err := readEvidenceFile(root, tc.path, tc.offset); err == nil {
			t.Errorf("readEvidenceFile(%q, %d) unexpectedly succeeded", tc.path, tc.offset)
		}
	}
}

func TestEvidenceToolsAreRegisteredAndArgumentsAreStrict(t *testing.T) {
	for _, name := range []string{"list_evidence", "read_evidence"} {
		if _, ok := toolSpecs[name]; !ok {
			t.Fatalf("tool %q is not registered", name)
		}
	}
	if _, err := decodeToolArgs("read_evidence", toolSpecs["read_evidence"], json.RawMessage(`{"source_id":"configured-evidence","path":"postgres/failover.log","offset":12}`)); err != nil {
		t.Fatal(err)
	}
	if _, err := decodeToolArgs("read_evidence", toolSpecs["read_evidence"], json.RawMessage(`{"source_id":"configured-evidence","path":"postgres/failover.log","shell":"cat"}`)); err == nil {
		t.Fatal("unknown argument was accepted")
	}
	if _, err := decodeToolArgs("read_evidence", toolSpecs["read_evidence"], json.RawMessage(`{"path":"postgres/failover.log","offset":12}`)); err == nil {
		t.Fatal("missing required source_id was accepted")
	}
	if _, err := decodeToolArgs("read_evidence", toolSpecs["read_evidence"], json.RawMessage(`{"source_id":"configured-evidence","path":"x","offset":-1}`)); err == nil {
		t.Fatal("negative offset was accepted")
	}
}

func TestEvidenceToolDispatchUsesOnlyEvidenceRoot(t *testing.T) {
	root := evidenceTestRoot(t)
	writeEvidenceTestFile(t, root, "postgres/incident.txt", "failover observed", time.Time{})
	d := &dispatcher{now: time.Now}

	listRaw, isErr, _ := d.execute(context.Background(), "list_evidence", json.RawMessage(`{"filter":"postgres"}`), "kubernetes")
	if isErr || !strings.Contains(listRaw, "incident.txt") {
		t.Fatalf("list_evidence result: err=%v body=%s", isErr, listRaw)
	}
	readRaw, isErr, _ := d.execute(context.Background(), "read_evidence", json.RawMessage(`{"source_id":"configured-evidence","path":"postgres/incident.txt"}`), "kubernetes")
	if isErr || !strings.Contains(readRaw, "failover observed") {
		t.Fatalf("read_evidence result: err=%v body=%s", isErr, readRaw)
	}
}

func TestEvidenceRegistrySupportsManyToManyDatabaseAndScopeLinks(t *testing.T) {
	repo := t.TempDir()
	t.Setenv("RUNSHORE_EVIDENCE_DIR", "")
	t.Setenv("RUNSHORE_REPO_ROOT", repo)
	configDir := filepath.Join(repo, "shared", "config")
	if err := os.MkdirAll(configDir, 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(configDir, "scopes.json"), []byte(`{}`), 0o600); err != nil {
		t.Fatal(err)
	}

	evidenceRoot := filepath.Join(repo, "runtime", "evidence")
	if err := os.MkdirAll(evidenceRoot, 0o700); err != nil {
		t.Fatal(err)
	}
	sourceTime := time.Date(2026, 10, 31, 20, 11, 3, 0, time.UTC)
	writeEvidenceTestFile(t, evidenceRoot, "shared/cluster-event.log", "pod scheduled", sourceTime)

	postgresRoot := filepath.Join(repo, "runtime", "replication", "postgres")
	if err := os.MkdirAll(postgresRoot, 0o700); err != nil {
		t.Fatal(err)
	}
	writeEvidenceTestFile(t, postgresRoot, "replication-state.txt", "replica streaming", sourceTime.Add(time.Minute))

	registry := evidenceSourceRegistry{Version: 1, Sources: []evidenceSource{
		{
			ID: "shared-platform", Name: "Shared platform evidence", Path: "runtime/evidence", Category: "shared",
			Databases: []string{"postgres", "mysql", "mongodb", "sybase"},
			Scopes:    []string{"docker", "kubernetes", "aws", "azure", "gcp"},
		},
		{
			ID: "postgres-replication", Name: "PostgreSQL replication evidence", Path: "runtime/replication/postgres", Category: "replication",
			Databases: []string{"postgres"}, Scopes: []string{"kubernetes", "aws"},
		},
	}}
	encoded, err := json.Marshal(registry)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(configDir, "evidence_sources.json"), encoded, 0o600); err != nil {
		t.Fatal(err)
	}

	for _, pair := range [][2]string{{"postgres", "kubernetes"}, {"mysql", "aws"}, {"mongodb", "azure"}, {"sybase", "gcp"}} {
		if !sourceMatches(registry.Sources[0], pair[0], pair[1]) {
			t.Errorf("shared source should link database=%s scope=%s", pair[0], pair[1])
		}
	}
	if !sourceMatches(registry.Sources[0], "postgres", "docker") {
		t.Fatal("shared source should also link postgres/docker")
	}

	mysqlData, err := buildEvidenceCatalogue("cluster-event", "mysql", "aws")
	if err != nil {
		t.Fatal(err)
	}
	if mysqlData.TotalMatched != 1 || len(mysqlData.Files) != 1 {
		t.Fatalf("mysql/aws catalogue = total %d, files %d; want 1/1", mysqlData.TotalMatched, len(mysqlData.Files))
	}
	entry := mysqlData.Files[0]
	if entry.SourceID != "shared-platform" || entry.SourcePath != "runtime/evidence" || entry.Path != "shared/cluster-event.log" {
		t.Fatalf("source link metadata was not retained: %+v", entry)
	}
	if want := sourceTime.Format(time.RFC3339); entry.ModifiedAt != want {
		t.Fatalf("modified_at = %q, want source file timestamp %q", entry.ModifiedAt, want)
	}

	postgresData, err := buildEvidenceCatalogue("", "postgres", "kubernetes")
	if err != nil {
		t.Fatal(err)
	}
	if postgresData.TotalMatched != 2 || len(postgresData.Files) != 2 {
		t.Fatalf("postgres/kubernetes catalogue = total %d, files %d; want 2/2 from two source trees", postgresData.TotalMatched, len(postgresData.Files))
	}
	seenSources := map[string]bool{}
	for _, file := range postgresData.Files {
		seenSources[file.SourceID] = true
	}
	if !seenSources["shared-platform"] || !seenSources["postgres-replication"] {
		t.Fatalf("postgres catalogue did not aggregate both source trees: %+v", seenSources)
	}
}

func TestReadEvidenceEnforcesRegistryDatabaseAndScopeLinks(t *testing.T) {
	repo := t.TempDir()
	t.Setenv("RUNSHORE_EVIDENCE_DIR", "")
	t.Setenv("RUNSHORE_REPO_ROOT", repo)
	if err := os.MkdirAll(filepath.Join(repo, "shared", "config"), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repo, "shared", "config", "scopes.json"), []byte(`{}`), 0o600); err != nil {
		t.Fatal(err)
	}
	evidenceRoot := filepath.Join(repo, "runtime", "replication", "postgres")
	if err := os.MkdirAll(evidenceRoot, 0o700); err != nil {
		t.Fatal(err)
	}
	writeEvidenceTestFile(t, evidenceRoot, "replication/result.txt", "replica recovered", time.Time{})
	registry := evidenceSourceRegistry{Version: 1, Sources: []evidenceSource{{
		ID: "postgres-replication", Name: "PostgreSQL replication", Path: "runtime/replication/postgres", Category: "replication",
		Databases: []string{"postgres"}, Scopes: []string{"kubernetes", "aws"},
	}}}
	encoded, err := json.Marshal(registry)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repo, "shared", "config", "evidence_sources.json"), encoded, 0o600); err != nil {
		t.Fatal(err)
	}
	d := &dispatcher{now: time.Now}

	allowed, isErr, _ := d.execute(context.Background(), "read_evidence", json.RawMessage(`{"source_id":"postgres-replication","path":"replication/result.txt","database":"postgres","scope":"kubernetes"}`), "kubernetes")
	if isErr || !strings.Contains(allowed, "replica recovered") {
		t.Fatalf("linked source should be readable: err=%v body=%s", isErr, allowed)
	}
	for _, input := range []string{
		`{"source_id":"postgres-replication","path":"replication/result.txt","database":"mysql","scope":"kubernetes"}`,
		`{"source_id":"postgres-replication","path":"replication/result.txt","database":"postgres","scope":"docker"}`,
	} {
		body, failed, _ := d.execute(context.Background(), "read_evidence", json.RawMessage(input), "kubernetes")
		if failed || !strings.Contains(body, "not linked") {
			t.Fatalf("unlinked source association should be unavailable: err=%v body=%s", failed, body)
		}
	}
}

func TestShippedEvidenceSourceRegistryValidatesAllDatabases(t *testing.T) {
	t.Setenv("RUNSHORE_EVIDENCE_DIR", "")
	t.Setenv("RUNSHORE_REPO_ROOT", "")
	_, registry, err := loadEvidenceSourceRegistry()
	if err != nil {
		t.Fatalf("shipped evidence registry did not validate: %v", err)
	}
	for _, database := range []string{"postgres", "mysql", "mongodb", "sybase"} {
		found := false
		for _, source := range registry.Sources {
			if containsString(source.Databases, database) {
				found = true
				break
			}
		}
		if !found {
			t.Errorf("no registered evidence source for database %q", database)
		}
	}
	if len(registry.Sources) != 42 {
		t.Fatalf("registered evidence source count = %d, want 42", len(registry.Sources))
	}
}

func TestEvidenceSourcePathAllowsOnlyDatabaseSpecificRuntimeLogs(t *testing.T) {
	for _, path := range []string{"runtime/logs/postgres", "runtime/logs/mysql"} {
		if got, err := validEvidenceSourcePath(path); err != nil || got != path {
			t.Errorf("validEvidenceSourcePath(%q) = %q, %v; want allowed", path, got, err)
		}
	}
	for _, path := range []string{"runtime/results", "runtime/logs/newrelic", "runtime/logs/pmm", "runtime/logs/splunk", "runtime/assessments/mongodb"} {
		if got, err := validEvidenceSourcePath(path); err != nil || got != path {
			t.Errorf("validEvidenceSourcePath(%q) = %q, %v; want allowed (dbplat-registry-gaps)", path, got, err)
		}
	}
	for _, path := range []string{"runtime/logs/unknown", "runtime/logs/mysql/private", "runtime/logs", "runtime/results/private", "runtime", "runtime/logs/newrelic/x", "shared/config", "secure.sh"} {
		if _, err := validEvidenceSourcePath(path); err == nil {
			t.Errorf("validEvidenceSourcePath(%q) unexpectedly succeeded", path)
		}
	}
}
