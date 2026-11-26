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
	{ID: "newrelic", Label: "New Relic"},
	{ID: "splunk", Label: "Splunk"},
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
			line.Status, line.Detail, line.Agents = collectorReading(t.ID, monitor)
		}
		out = append(out, line)
	}
	return out
}

// collectorReading reads a connected tool's state from the monitoring reading. Only PMM is
// connected today; a new tool adds its case here.
func collectorReading(tool string, monitor json.RawMessage) (string, string, json.RawMessage) {
	if tool != "pmm" {
		return "unknown", "", nil
	}
	if len(monitor) == 0 || string(monitor) == "null" {
		return "unknown", "No monitoring reading yet.", nil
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
