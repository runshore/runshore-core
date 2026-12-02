package routes

// Collectors: where RunShore sends a database's monitoring, one line per observability tool.
// Every database engine and every tool goes through this one list, so adding a tool (e.g. Datadog)
// or an engine (e.g. MariaDB) is an entry here plus its checker, with no screen change.

import (
	"encoding/json"
	"strings"
)

// collectorTool is an observability tool RunShore knows.
//
//	Engines:   the engines the tool can watch (empty = every engine).
//	Connected: RunShore registers databases with this tool and can check it. A tool that is
//	           not connected yet is listed as "not_connected", so the gap stays visible.
type collectorTool struct {
	ID        string
	Label     string
	Engines   []string
	Connected bool
}

var collectorTools = []collectorTool{
	{ID: "pmm", Label: "PMM", Engines: []string{"mysql", "postgresql", "mongodb"}, Connected: true},
	{ID: "newrelic", Label: "New Relic", Engines: []string{"mysql", "postgresql", "mongodb", "sybase"}, Connected: true},
	{ID: "splunk", Label: "Splunk", Engines: []string{"mysql", "postgresql", "mongodb", "sybase"}, Connected: true}, // runshore-cdb-splunk
}

// collectorStatus is one line of the Collector box.
//
//	Status: registered | not_registered | unknown (no reading) | not_connected | not_supported
type collectorStatus struct {
	Tool   string          `json:"tool"`
	Label  string          `json:"label"`
	Status string          `json:"status"`
	Detail string          `json:"detail,omitempty"`
	Agents json.RawMessage `json:"agents,omitempty"`
}

func (t collectorTool) supports(engine string) bool {
	if len(t.Engines) == 0 {
		return true
	}
	for _, e := range t.Engines {
		if e == strings.ToLower(engine) {
			return true
		}
	}
	return false
}

// customerDBCollectors builds the Collector lines for a database of this engine. monitor is the
// adapter's MONITOR_JSON reading (PMM); nil when there is none.
func customerDBCollectors(engine string, monitor json.RawMessage) []collectorStatus {
	out := make([]collectorStatus, 0, len(collectorTools))
	for _, t := range collectorTools {
		line := collectorStatus{Tool: t.ID, Label: t.Label}
		switch {
		case !t.supports(engine):
			line.Status = "not_supported"
			line.Detail = t.Label + " does not support " + engineLabel(engine) + "."
		case !t.Connected:
			line.Status = "not_connected"
			line.Detail = "RunShore does not send databases to " + t.Label + " yet."
		default:
			// runshore-monitor-all: this reading is PMM's; other tools have their own (customerDBCollectorsFor).
			var reading json.RawMessage
			if t.ID == "pmm" {
				reading = monitor
			}
			line.Status, line.Detail, line.Agents = collectorReading(t.ID, reading)
		}
		out = append(out, line)
	}
	return out
}

// customerDBCollectorsFor (runshore-monitor-all): one line per tool for this database, from each
// registered tool's own reading. A tool the database is not registered with says so.
func customerDBCollectorsFor(rec customerDB, readings map[string]json.RawMessage) []collectorStatus {
	out := make([]collectorStatus, 0, len(collectorTools))
	for _, t := range collectorTools {
		line := collectorStatus{Tool: t.ID, Label: t.Label}
		switch {
		case !t.supports(rec.Engine):
			line.Status = "not_supported"
			line.Detail = t.Label + " does not support " + engineLabel(rec.Engine) + "."
		case !t.Connected:
			line.Status = "not_connected"
			line.Detail = "RunShore does not send databases to " + t.Label + " yet."
		case !customerDBAsked(readings, t.ID) && !customerDBRegisteredWith(rec, t.ID):
			line.Status = "not_registered"
			line.Detail = "Not registered with " + t.Label + "."
		default:
			line.Status, line.Detail, line.Agents = collectorReading(t.ID, readings[t.ID])
		}
		out = append(out, line)
	}
	return out
}

// customerDBAsked: the tool was asked (PMM always is), so its own reading decides its line.
func customerDBAsked(readings map[string]json.RawMessage, tool string) bool {
	_, ok := readings[tool]
	return ok
}

func customerDBRegisteredWith(rec customerDB, tool string) bool {
	if tool == "pmm" {
		return rec.Registered
	}
	return rec.Tools[tool]
}

func collectorLabel(tool string) string {
	for _, t := range collectorTools {
		if t.ID == tool {
			return t.Label
		}
	}
	return tool
}

// collectorReading reads a connected tool's state from that tool's own monitoring reading.
// PMM: {"registered", "service_id", "agents", ...}. New Relic and later tools:
// {"tool", "registered", "collector"} (nr_monitor_json).
func collectorReading(tool string, monitor json.RawMessage) (string, string, json.RawMessage) {
	if len(monitor) == 0 || string(monitor) == "null" {
		return "unknown", "No monitoring reading yet.", nil
	}
	if tool != "pmm" {
		var g struct {
			Registered bool   `json:"registered"`
			Collector  string `json:"collector"`
		}
		if err := json.Unmarshal(monitor, &g); err != nil {
			return "unknown", "The monitoring reading could not be read.", nil
		}
		if !g.Registered {
			return "not_registered", "Not registered in " + collectorLabel(tool) + ".", nil
		}
		detail := ""
		if g.Collector != "" {
			detail = "Collector: " + g.Collector
		}
		return "registered", detail, nil
	}
	var m struct {
		Registered bool            `json:"registered"`
		ServiceID  string          `json:"service_id"`
		Agents     json.RawMessage `json:"agents"`
	}
	if err := json.Unmarshal(monitor, &m); err != nil {
		return "unknown", "The monitoring reading could not be read.", nil
	}
	if !m.Registered {
		return "not_registered", "Not registered in PMM.", nil
	}
	agents := m.Agents
	if len(agents) == 0 || string(agents) == "null" {
		agents = nil
	}
	return "registered", "", agents
}

func engineLabel(engine string) string {
	switch strings.ToLower(engine) {
	case "mysql":
		return "MySQL"
	case "postgresql":
		return "PostgreSQL"
	case "mongodb":
		return "MongoDB"
	case "sybase":
		return "SAP ASE (Sybase)"
	case "mariadb":
		return "MariaDB"
	}
	return engine
}
