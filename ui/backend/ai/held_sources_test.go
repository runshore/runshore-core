package ai

// held_sources_test.go - RunShore 2 r5 phase 2. A source that is listed in
// knowledge/manifest.txt as a commented line of the form
//
//	# HELD (<reason>): <path>
//
// is held back from the package until its owner supplies a customer-safe version.
// Evaluation cases that need a held source are marked "awaiting_source": true.
// They stay in the suite (nothing is deleted), but they are not checked against
// the package, and they are not scored, until the source ships.

import (
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
)

var heldSourceLine = regexp.MustCompile(`^# HELD \(.*\): (\S+)$`)

// readHeldSources returns the held manifest paths.
func readHeldSources(t *testing.T, repoRoot string) map[string]bool {
	t.Helper()
	data, err := os.ReadFile(filepath.Join(repoRoot, "knowledge", "manifest.txt"))
	if err != nil {
		t.Fatalf("read knowledge/manifest.txt: %v", err)
	}
	held := map[string]bool{}
	for _, line := range strings.Split(string(data), "\n") {
		if m := heldSourceLine.FindStringSubmatch(strings.TrimSpace(line)); m != nil {
			held[m[1]] = true
		}
	}
	return held
}

// checkAwaitingSources reports a problem for each source of an awaiting case
// that is neither present in the package, nor held, nor in the private
// patch_scripts folder (which a release package never contains).
func checkAwaitingSources(t *testing.T, repoRoot, id string, sources []string, held map[string]bool) {
	t.Helper()
	anyHeld := false
	for _, s := range sources {
		switch {
		case held[s]:
			anyHeld = true
		case strings.HasPrefix(s, "patch_scripts/"):
		default:
			if info, err := os.Stat(filepath.Join(repoRoot, filepath.FromSlash(s))); err != nil || info.Size() == 0 {
				t.Errorf("case %q is awaiting a source but %q is neither shipped nor listed as held in knowledge/manifest.txt", id, s)
			}
		}
	}
	if !anyHeld {
		t.Errorf("case %q is marked awaiting_source but none of its sources is held; remove the mark", id)
	}
}

func TestHeldSourcesAreNotShippedAndNotLoaded(t *testing.T) {
	repoRoot := filepath.Clean(filepath.Join("..", "..", ".."))
	held := readHeldSources(t, repoRoot)
	listed := map[string]bool{}
	for _, e := range readManifest(t, repoRoot) {
		listed[e] = true
	}
	for path := range held {
		if listed[path] {
			t.Errorf("%q is both held and listed in the manifest", path)
		}
	}
}
