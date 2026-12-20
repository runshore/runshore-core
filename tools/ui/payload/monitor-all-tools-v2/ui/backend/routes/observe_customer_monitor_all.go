package routes

// runshore-monitor-all: the Monitor check asks every tool that may hold the database, each through
// its own adapter's "monitor" action:
//   - PMM: always (for the engines it supports), as before. PMM itself says whether the database is
//     registered with it, so its own reading decides its line.
//   - New Relic and later tools: when the database's record says it is registered with them.
// A PMM "not registered" answer is a warning, not a failure, when another tool holds the database.

import "encoding/json"

// customerDBMonitorRunner runs one tool's adapter (a variable so tests can replace it).
var customerDBMonitorRunner = runCustomerDBToolScript

// customerDBMonitorTools: the tools to ask for this database, PMM first.
func customerDBMonitorTools(rec customerDB) []string {
	out := []string{}
	for _, t := range collectorTools {
		if !t.Connected || !t.supports(rec.Engine) {
			continue
		}
		if t.ID == "pmm" || customerDBRegisteredWith(rec, t.ID) {
			out = append(out, t.ID)
		}
	}
	return out
}

// customerDBMonitorAll returns the checks (each prefixed with its tool), the overall result, PMM's
// own reading (the Monitor details use it) and the collector lines.
func customerDBMonitorAll(root string, rec customerDB) ([]customerDBCheck, string, json.RawMessage, []collectorStatus) {
	checks := []customerDBCheck{}
	readings := map[string]json.RawMessage{}
	var pmmReading json.RawMessage
	tools := customerDBMonitorTools(rec)
	others := 0
	for _, id := range tools {
		if id != "pmm" {
			others++
		}
	}
	result := "OK"
	if len(tools) == 0 {
		checks = append(checks, customerDBCheck{Status: "FAIL", Text: rec.Name + " is not registered with any monitoring tool yet (Databases, then Registration)."})
		result = "FAIL"
	}
	for _, id := range tools {
		label := collectorLabel(id)
		c, r, _, out := customerDBMonitorRunner(root, rec, "monitor", id)
		reading := parseCustomerDBJSONLine(out, "MONITOR_JSON ")
		readings[id] = reading
		// PMM not holding the database is expected when another tool does.
		soft := false
		if id == "pmm" {
			pmmReading = reading
			soft = others > 0 && !rec.Registered && !readingRegistered(reading)
		}
		for _, x := range c {
			if soft && x.Status == "FAIL" {
				x.Status = "WARN"
			}
			x.Text = label + ": " + x.Text
			checks = append(checks, x)
		}
		if r != "OK" {
			if len(c) == 0 {
				status := "FAIL"
				if soft {
					status = "WARN"
				}
				checks = append(checks, customerDBCheck{Status: status, Text: label + ": " + customerDBLastLines(out, 2)})
			}
			if !soft {
				result = "FAIL"
			}
		}
	}
	return checks, result, pmmReading, customerDBCollectorsFor(rec, readings)
}

// readingRegistered: the tool's own reading says the database is registered with it.
func readingRegistered(reading json.RawMessage) bool {
	var m struct {
		Registered bool `json:"registered"`
	}
	return len(reading) > 0 && json.Unmarshal(reading, &m) == nil && m.Registered
}
