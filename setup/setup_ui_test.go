package main

import (
	"regexp"
	"strings"
	"testing"
)

var ansiCodes = regexp.MustCompile(`\x1b\[[0-9;]*[A-Za-z]`)

func plainView(m model) string { return ansiCodes.ReplaceAllString(m.View().Content, "") }

func TestUISelectingTheSavedCloudIsNotDrift(t *testing.T) {
	for _, c := range []struct{ scope, tile string }{
		{"aws", "AWS"}, {"azure", "Azure"}, {"gcp", "GCP"}, {"kubernetes", "Kubernetes"},
	} {
		t.Setenv("PLATFORM_SCOPE", c.scope)
		t.Setenv("PLATFORM_TYPE", "")
		m := initialModel()
		m.activeProvider = providerIndexOK(c.tile)
		m.applySelection()
		if m.driftBlocked {
			t.Errorf("scope %s + selecting %s reported drift", c.scope, c.tile)
		}
	}
}

func TestUINothingSelectedAtStart(t *testing.T) {
	t.Setenv("PLATFORM_SCOPE", "")
	t.Setenv("PLATFORM_TYPE", "")
	v := plainView(initialModel())
	if strings.Contains(v, "●") {
		t.Error("no environment is chosen yet, so no tile may show ●")
	}
	if strings.Contains(v, "Ready to continue") || !strings.Contains(v, "Select an environment") {
		t.Error("readiness must ask for a selection, not claim alignment")
	}
	if !strings.Contains(v, "not selected") {
		t.Error("platform line must say not selected")
	}
}

func TestUIPlatformFromEnvironmentMarksTheRightTile(t *testing.T) {
	for env, tile := range map[string]string{"eks": "AWS", "aws": "AWS", "aks": "Azure", "gke": "GCP", "kubernetes": "Kubernetes"} {
		t.Setenv("PLATFORM_SCOPE", "")
		t.Setenv("PLATFORM_TYPE", env)
		m := initialModel()
		v := plainView(m)
		if !strings.Contains(v, "● "+tile) || strings.Count(v, "●") != 1 {
			t.Errorf("PLATFORM_TYPE=%s should mark only %s", env, tile)
		}
		if m.activeProvider != providerIndexOK(tile) {
			t.Errorf("PLATFORM_TYPE=%s: cursor should start on %s", env, tile)
		}
	}
}

func TestUIUnknownPlatformIsNotSilentlyDocker(t *testing.T) {
	t.Setenv("PLATFORM_SCOPE", "")
	t.Setenv("PLATFORM_TYPE", "openshift")
	if v := plainView(initialModel()); strings.Contains(v, "●") {
		t.Error("an unknown PLATFORM_TYPE must not mark Docker as chosen")
	}
}

func TestUITilesHaveAGap(t *testing.T) {
	t.Setenv("PLATFORM_SCOPE", "")
	t.Setenv("PLATFORM_TYPE", "")
	v := plainView(initialModel())
	if strings.Contains(v, "╗╭") || strings.Contains(v, "╮╭") {
		t.Error("tiles touch each other; expected a one-space gap")
	}
}

func TestUIEnterThenQuitIsClean(t *testing.T) {
	t.Setenv("PLATFORM_SCOPE", "")
	t.Setenv("PLATFORM_TYPE", "gke")
	m := initialModel()
	if m.activeProvider != providerIndexOK("GCP") {
		t.Fatal("cursor should start on the chosen platform")
	}
	m.applySelection()
	v := plainView(m)
	if !strings.Contains(v, "GCP (gke)") || !strings.Contains(v, "● GCP") || !strings.Contains(v, "Ready to continue") {
		t.Fatalf("after Enter on GCP with scope gcp, expected aligned and GCP (gke):\n%s", v)
	}
}

// The Docker scope is hidden in setup, as in the UI: no Docker tile, and
// PLATFORM_TYPE=docker marks nothing and leaves the cursor on Kubernetes.
func TestUIDockerIsHidden(t *testing.T) {
	t.Setenv("PLATFORM_SCOPE", "")
	t.Setenv("PLATFORM_TYPE", "docker")
	m := initialModel()
	v := plainView(m)
	if strings.Contains(v, "Docker") {
		t.Errorf("setup must not offer the Docker scope:\n%s", v)
	}
	if strings.Contains(v, "●") {
		t.Error("PLATFORM_TYPE=docker must not mark any tile")
	}
	if m.providers[m.activeProvider] != "Kubernetes" {
		t.Errorf("cursor should start on Kubernetes, got %s", m.providers[m.activeProvider])
	}
}
