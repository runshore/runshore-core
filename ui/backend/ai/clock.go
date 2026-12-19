package ai

// clock.go -- tell the assistant what time it is (2026-10-07).
//
// The assistant only knows what its tools return, and no tool returned the
// time: asked "what time is it?" it had no answer, and it could not tell how
// old a tool's observed_at timestamp was. The current server time is now
// added to the system prompt on every request.

import (
	"fmt"
	"time"
)

// currentTimeLine renders the clock line for the system prompt.
func currentTimeLine(now time.Time) string {
	return fmt.Sprintf("CURRENT TIME (platform server clock, authoritative): %s; %s UTC. "+
		"Use it to answer questions about the current date or time and to judge how long ago each tool result's observed_at was.",
		now.Format("Monday 2 January 2006, 15:04 MST (UTC-07:00)"),
		now.UTC().Format("2006-01-02 15:04"))
}

// nowLine is what the prompt uses (separate so tests can fix the time).
func nowLine() string { return currentTimeLine(time.Now()) }
