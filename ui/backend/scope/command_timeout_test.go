package scope

import (
	"testing"
	"time"
)

func TestScopeCommandIsStoppedAtTheLimit(t *testing.T) {
	old := scopeCommandTimeout
	scopeCommandTimeout = 500 * time.Millisecond
	defer func() { scopeCommandTimeout = old }()

	start := time.Now()
	err := scopeCommand("sleep", "30").Run()
	if err == nil {
		t.Fatal("expected an error from a command that outlives the limit")
	}
	if took := time.Since(start); took > 5*time.Second {
		t.Fatalf("command was not stopped in time: %v", took)
	}
}

func TestGetDoesNotWaitForAScopeChange(t *testing.T) {
	m := &Manager{root: t.TempDir()}
	Lock() // a scope change in progress
	defer Unlock()

	done := make(chan struct{})
	go func() {
		_, _ = m.Get()
		close(done)
	}()
	select {
	case <-done:
	case <-time.After(2 * time.Second):
		t.Fatal("Get blocked while a scope change held the lock")
	}
}
