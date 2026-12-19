package ai

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// learnFixture builds docs/ and patch_scripts/ side by side, as in the repo.
func learnFixture(t *testing.T) (string, map[string]string) {
	t.Helper()
	t.Setenv("RUNSHORE_KNOWLEDGE_DIR", "")
	t.Setenv("DBPLAT_PATCH_SCRIPTS_DIR", "")
	base := t.TempDir()
	docs := filepath.Join(base, "docs")
	scripts := filepath.Join(base, "patch_scripts")
	long := strings.Repeat("Steps that worked, with the exact commands. ", 8)
	writeDoc(t, docs, "troubleshooting/pxc-crash.md", "# PXC crash recovery\n\n## Symptom\nwsrep stalls after failover.\n\n## Fix\n"+long+"\npassword=hunter2\n")
	writeDoc(t, docs, "reference/knowledge/minikube.md", "Minikube notes without a heading.\n"+long)
	writeDoc(t, docs, "runbooks/empty.md", "")
	writeDoc(t, docs, "reference/template.md", "# Aws\n\n## When to Use\nDescribe when this procedure, deployment plan or decision applies.\n"+long)
	writeDoc(t, docs, "notes.txt", "not markdown "+long)
	writeDoc(t, scripts, "03-pxc-crash-recovery-toolkit.md", "# PXC toolkit\n\nRecover a stalled PXC node.\n"+long)
	writeDoc(t, scripts, "fix.sh", "#!/bin/bash\necho pxc stalled recovery\n")
	return base, map[string]string{"docs": docs, "patch_scripts": scripts}
}

func TestLearnIndexListsRealDocsAndHidesPlaceholders(t *testing.T) {
	_, roots := learnFixture(t)
	entries, hidden := learnIndex(roots)
	if hidden != 2 {
		t.Fatalf("hidden = %d, want 2 (empty file and unfilled template)", hidden)
	}
	got := map[string]learnEntry{}
	for _, e := range entries {
		got[e.File] = e
	}
	if len(got) != 3 {
		t.Fatalf("entries = %v, want 3 Markdown documents", entries)
	}
	if e := got["docs/troubleshooting/pxc-crash.md"]; e.Group != "Troubleshooting fixes" || e.Title != "PXC crash recovery" {
		t.Fatalf("troubleshooting entry = %+v", e)
	}
	if e := got["patch_scripts/03-pxc-crash-recovery-toolkit.md"]; e.Group != "Incident guides" || e.Title != "PXC toolkit" {
		t.Fatalf("incident entry = %+v", e)
	}
	if e := got["docs/reference/knowledge/minikube.md"]; e.Group != "Reference" || e.Title != "minikube" {
		t.Fatalf("reference entry = %+v", e)
	}
	if _, ok := got["docs/notes.txt"]; ok {
		t.Fatal("non-Markdown file listed")
	}
	if entries[0].Group != "Troubleshooting fixes" || entries[1].Group != "Incident guides" {
		t.Fatalf("group order = %s, %s; want fixes then incident guides first", entries[0].Group, entries[1].Group)
	}
	if g := learnGroup("docs/demos/x.md"); g != "Demos" {
		t.Fatalf("learnGroup(demos) = %q", g)
	}
	if g := learnGroup("docs/my-new_area/x.md"); g != "My new area" {
		t.Fatalf("learnGroup(fallback) = %q", g)
	}
}

func TestLearnReadDocMasksSecrets(t *testing.T) {
	_, roots := learnFixture(t)
	doc, err := learnReadDoc(roots, "docs/troubleshooting/pxc-crash.md")
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(doc.Text, "hunter2") || !strings.Contains(doc.Text, "[REDACTED]") {
		t.Fatalf("secret not masked: %q", doc.Text)
	}
	if doc.Title != "PXC crash recovery" || doc.Truncated {
		t.Fatalf("doc = %+v", doc)
	}
}

func TestLearnReadDocRefusesUnsafePaths(t *testing.T) {
	base, roots := learnFixture(t)
	if err := os.WriteFile(filepath.Join(base, "secret.md"), []byte("# outside\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(filepath.Join(base, "secret.md"), filepath.Join(roots["docs"], "link.md")); err != nil {
		t.Fatal(err)
	}
	for _, bad := range []string{
		"", "../secret.md", "docs/../secret.md", "docs/./troubleshooting/pxc-crash.md",
		"/etc/passwd.md", filepath.Join(base, "secret.md"), "tools/readme.md",
		"docs/notes.txt", "patch_scripts/fix.sh", "docs/link.md", "docs\\troubleshooting\\pxc-crash.md",
		"docs/missing.md",
	} {
		if _, err := learnReadDoc(roots, bad); err == nil {
			t.Errorf("learnReadDoc(%q) allowed, want refused", bad)
		}
	}
}

func TestLearnSearchMarksOpenableResults(t *testing.T) {
	_, roots := learnFixture(t)
	hits := learnSearch(roots, "pxc stalled")
	if len(hits) == 0 {
		t.Fatal("no results")
	}
	openable, script := false, false
	for _, h := range hits {
		if strings.HasSuffix(h.File, ".md") && h.Openable {
			openable = true
		}
		if strings.HasSuffix(h.File, ".sh") {
			script = true
			if h.Openable {
				t.Fatalf("script result marked openable: %+v", h)
			}
		}
	}
	if !openable || !script {
		t.Fatalf("hits = %+v, want an openable Markdown hit and a non-openable script hit", hits)
	}
	if len(learnSearch(roots, "")) != 0 {
		t.Fatal("empty query should return nothing")
	}
}
