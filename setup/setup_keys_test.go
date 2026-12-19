package main

// setup_keys_test.go -- the manual checklist, automated: each test starts the
// setup screen, presses real keys (arrows, Enter, q) through Update, and checks
// what the screen shows. No clicking needed: runs with every `go test`.

import (
	"strings"
	"testing"

	tea "charm.land/bubbletea/v2"
)

func pressKey(t *testing.T, m model, key string) model {
	t.Helper()
	var msg tea.KeyPressMsg
	switch key {
	case "up":
		msg = tea.KeyPressMsg{Code: tea.KeyUp}
	case "down":
		msg = tea.KeyPressMsg{Code: tea.KeyDown}
	case "left":
		msg = tea.KeyPressMsg{Code: tea.KeyLeft}
	case "right":
		msg = tea.KeyPressMsg{Code: tea.KeyRight}
	case "enter":
		msg = tea.KeyPressMsg{Code: tea.KeyEnter}
	default: // a printable key such as q, h, j, k, l
		msg = tea.KeyPressMsg{Code: rune(key[0]), Text: key}
	}
	next, _ := m.Update(msg)
	return next.(model)
}

func pressKeys(t *testing.T, m model, keys ...string) model {
	t.Helper()
	for _, k := range keys {
		m = pressKey(t, m, k)
	}
	return m
}

func startScreen(t *testing.T, scope, platform string) model {
	t.Helper()
	t.Setenv("PLATFORM_SCOPE", scope)
	t.Setenv("PLATFORM_TYPE", platform)
	return initialModel()
}

func mustShow(t *testing.T, m model, want ...string) {
	t.Helper()
	v := plainView(m)
	for _, w := range want {
		if !strings.Contains(v, w) {
			t.Errorf("screen should show %q:\n%s", w, v)
		}
	}
}

func cursorOn(t *testing.T, m model, tile string) {
	t.Helper()
	if got := m.providers[m.activeProvider]; got != tile {
		t.Errorf("cursor on %s, want %s", got, tile)
	}
}

// 1. Navigation: arrows and h/j/k/l reach every tile and never leave the grid.
func TestKeysNavigation(t *testing.T) {
	m := startScreen(t, "", "")
	cursorOn(t, m, "Kubernetes") // Docker is hidden: Kubernetes is the first tile
	m = pressKeys(t, m, "right", "right")
	cursorOn(t, m, "Azure")
	m = pressKey(t, m, "right") // already at the edge
	cursorOn(t, m, "Azure")
	m = pressKey(t, m, "down") // Azure has nothing below it: nearest tile on the last row
	cursorOn(t, m, "GCP")
	m = pressKeys(t, m, "left", "up")
	cursorOn(t, m, "Kubernetes")
	m = pressKeys(t, m, "l", "j") // vim keys
	cursorOn(t, m, "GCP")
	m = pressKeys(t, m, "up", "up", "up", "left", "left", "left")
	cursorOn(t, m, "Kubernetes")
	if strings.Count(plainView(m), "╔") != 1 {
		t.Error("exactly one tile must show the cursor (double border)")
	}
}

// 2. Choosing: Enter marks the tile with ● and shows the platform.
func TestKeysChoosing(t *testing.T) {
	m := startScreen(t, "", "")
	mustShow(t, m, "not selected", "Select an environment")
	m = pressKeys(t, m, "enter") // the cursor starts on Kubernetes
	mustShow(t, m, "● Kubernetes", "Platform        : kubernetes", "Ready to continue")
	m = pressKeys(t, m, "down", "enter")
	mustShow(t, m, "● GCP", "GCP (gke)")
	if strings.Contains(plainView(m), "● Kubernetes") {
		t.Error("choosing GCP must move the ● away from Kubernetes")
	}
}

// 5. Platform already set from the environment.
func TestKeysPlatformFromEnvironment(t *testing.T) {
	m := startScreen(t, "", "gke")
	cursorOn(t, m, "GCP")
	mustShow(t, m, "● GCP", "GCP (gke)")
}

// 6. Exit: q, Esc and Ctrl+C quit cleanly; the screen says so.
func TestKeysExit(t *testing.T) {
	for _, k := range []tea.KeyPressMsg{
		{Code: 'q', Text: "q"},
		{Code: tea.KeyEscape},
		{Code: 'c', Mod: tea.ModCtrl},
	} {
		m := startScreen(t, "", "")
		next, cmd := m.Update(k)
		if cmd == nil {
			t.Errorf("%s did not quit", k.String())
			continue
		}
		if _, ok := cmd().(tea.QuitMsg); !ok {
			t.Errorf("%s did not send Quit", k.String())
		}
		if !strings.Contains(next.(model).View().Content, "terminated cleanly") {
			t.Errorf("%s: exit message missing", k.String())
		}
		if next.(model).View().AltScreen {
			t.Errorf("%s: the exit screen must leave full-screen mode so the terminal is restored", k.String())
		}
	}
}
