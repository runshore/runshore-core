package routes

// tei_control_logic.go - RunShore 2 r5 phase 10. The decision for the Ask AI search
// (TEI) on/off button, kept free of the web framework so it is easy to test.
//
// Only two actions exist, "on" and "off". The script text is built from this table and
// never from request input, so nothing a caller sends can become a command.

import (
	"bytes"
	"encoding/json"
	"net/http"
	"strings"
)

const teiScriptPrefix = "bash scripts/maintenance/tei_control.sh "

var teiScripts = map[string]string{
	"on":     teiScriptPrefix + "on",
	"off":    teiScriptPrefix + "off",
	"status": teiScriptPrefix + "status",
}

type teiDecision struct {
	Status int    // HTTP status to answer with; 200 means run Script
	Script string // fixed script text, only when Status is 200
	Error  string // short fixed message otherwise
}

// decideTEIPost checks a POST /api/v1/ai/tei request. running says whether a TEI
// action is already in progress.
func decideTEIPost(contentType string, body []byte, running bool) teiDecision {
	// A browser page on another site cannot send application/json without the CORS
	// preflight, which the backend only allows for the RunShore UI.
	if !strings.HasPrefix(strings.ToLower(strings.TrimSpace(contentType)), "application/json") {
		return teiDecision{Status: http.StatusUnsupportedMediaType, Error: "Send the request as JSON."}
	}
	if len(body) == 0 || len(body) > 256 {
		return teiDecision{Status: http.StatusBadRequest, Error: "Expected {\"action\":\"on\"} or {\"action\":\"off\"}."}
	}
	var req struct {
		Action string `json:"action"`
	}
	dec := json.NewDecoder(bytes.NewReader(body))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&req); err != nil || (req.Action != "on" && req.Action != "off") {
		return teiDecision{Status: http.StatusBadRequest, Error: "Expected {\"action\":\"on\"} or {\"action\":\"off\"}."}
	}
	if running {
		return teiDecision{Status: http.StatusConflict, Error: "A search service action is already running. Wait for it to finish."}
	}
	return teiDecision{Status: http.StatusOK, Script: teiScripts[req.Action]}
}
