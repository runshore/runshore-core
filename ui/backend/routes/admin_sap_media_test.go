package routes

// admin_sap_media_test.go (runshore-sap-media-v1) -- the ADMIN checklist and the ADMIN save check
// find the SAP ASE installer by the same rule as scripts/install/sap_media.sh resolve.

import (
	"path/filepath"
	"strings"
	"testing"
)

func TestResolveASEMediaRule(t *testing.T) {
	home := "/home/u"
	for _, c := range []struct {
		value, archive string
		fromSetting    bool
	}{
		{"", "/repo/software/sybase/media/ASE_Suite.linuxamd64.tgz", false},
		{"  ", "/repo/software/sybase/media/ASE_Suite.linuxamd64.tgz", false},
		{"<path to folder>", "/repo/software/sybase/media/ASE_Suite.linuxamd64.tgz", false},
		{"/data/sap", "/data/sap/ASE_Suite.linuxamd64.tgz", true},
		{"/data/sap/", "/data/sap/ASE_Suite.linuxamd64.tgz", true},
		{`"/data/sap"`, "/data/sap/ASE_Suite.linuxamd64.tgz", true},
		{"/data/sap/ASE_Suite.linuxamd64.tgz", "/data/sap/ASE_Suite.linuxamd64.tgz", true},
		{"/data/sap/ase-16.0-sp04.tar.gz", "/data/sap/ase-16.0-sp04.tar.gz", true},
		{"~/sap", "/home/u/sap/ASE_Suite.linuxamd64.tgz", true},
	} {
		a, s := resolveASEMedia(c.value, "/repo", home)
		if a != c.archive || s != c.fromSetting {
			t.Errorf("resolveASEMedia(%q) = %q, %v; want %q, %v", c.value, a, s, c.archive, c.fromSetting)
		}
	}
}

func sapChecklistItem(t *testing.T, repo, home, value string) checklistItem {
	t.Helper()
	return checklistByID(buildSetupChecklist(checklistEnv{
		repoRoot:     repo,
		home:         home,
		values:       map[string]string{"SYBASE_ASE_MEDIA": value},
		settingIsSet: func(string) bool { return false },
		secretExists: func(string, string) (bool, error) { return false, nil },
	}))["sybase_media"]
}

func TestSetupChecklistSAPMediaOneRule(t *testing.T) {
	repo, home, other := t.TempDir(), t.TempDir(), t.TempDir()

	// Nothing supplied: missing, and it says it is only for Sybase.
	if it := sapChecklistItem(t, repo, home, ""); it.Status != "missing" || !strings.Contains(it.Detail, "only needed if you use Sybase") {
		t.Errorf("nothing supplied: %q %q", it.Status, it.Detail)
	}
	// Setup staged it in the default folder, no setting: ok (it used to say "Not set").
	writeTestFile(t, filepath.Join(repo, "software/sybase/media/ASE_Suite.linuxamd64.tgz"), "x")
	if it := sapChecklistItem(t, repo, home, ""); it.Status != "ok" || !strings.Contains(it.Detail, "software/sybase/media") {
		t.Errorf("staged by setup: %q %q", it.Status, it.Detail)
	}
	// The setting is the file itself, with another name: ok.
	file := filepath.Join(other, "ase-16.0-sp04.tgz")
	writeTestFile(t, file, "x")
	if it := sapChecklistItem(t, repo, home, file); it.Status != "ok" || !strings.Contains(it.Detail, file) {
		t.Errorf("setting = file: %q %q", it.Status, it.Detail)
	}
	// A folder that only holds some other ASE_Suite*.tgz: not the installer (same rule as the build).
	if it := sapChecklistItem(t, repo, home, other); it.Status != "warn" || !strings.Contains(it.Detail, "RS-SAP-008") {
		t.Errorf("folder without ASE_Suite.linuxamd64.tgz: %q %q", it.Status, it.Detail)
	}
	// A setting that points nowhere is reported, never quietly replaced by the default folder.
	if it := sapChecklistItem(t, repo, home, "/no/such/folder"); it.Status != "warn" || !strings.Contains(it.Detail, "/no/such/folder") {
		t.Errorf("setting points nowhere: %q %q", it.Status, it.Detail)
	}
	// ~/ is the home folder.
	writeTestFile(t, filepath.Join(home, "sap/ASE_Suite.linuxamd64.tgz"), "x")
	if it := sapChecklistItem(t, repo, home, "~/sap"); it.Status != "ok" {
		t.Errorf("~/sap: %q %q", it.Status, it.Detail)
	}
}

func TestAdminSaveSAPMediaFolderOrFile(t *testing.T) {
	dir := t.TempDir()
	writeTestFile(t, filepath.Join(dir, "ASE_Suite.linuxamd64.tgz"), "x")
	if ok, msg := validateSingle("SYBASE_ASE_MEDIA", dir); !ok {
		t.Errorf("folder refused: %s", msg)
	}
	if ok, msg := validateSingle("SYBASE_ASE_MEDIA", filepath.Join(dir, "ASE_Suite.linuxamd64.tgz")); !ok {
		t.Errorf("file refused (the help text says a file is fine): %s", msg)
	}
	if ok, msg := validateSingle("SYBASE_ASE_MEDIA", filepath.Join(dir, "missing.tgz")); ok || !strings.Contains(msg, "or the full path to the file") {
		t.Errorf("missing file accepted, or no guidance: %v %s", ok, msg)
	}
	if ok, _ := validateSingle("SYBASE_ASE_MEDIA", t.TempDir()); ok {
		t.Errorf("empty folder accepted")
	}
}
