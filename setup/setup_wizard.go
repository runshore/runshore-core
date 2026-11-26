package main

// setup_wizard.go -- first-run setup after the environment screen
// (2026-10-09):
//
//	environment -> databases -> monitoring tools -> credentials -> summary
//
// Credentials are read from and saved through the platform's own ADMIN API
// (GET/POST /api/v1/admin/credentials, POST .../splunk-license), so the
// wizard and the ADMIN panel use one list, one validation and one store
// (shared/secrets/runtime/secrets.env). Nothing is duplicated here: the list,
// the "where to find it" help and the secret flag all come from the backend.
// Secret input is never shown on screen; paste is supported.

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"mime/multipart"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"

	tea "charm.land/bubbletea/v2"
	lg "charm.land/lipgloss/v2"
)

type wizardStep int

const (
	stepEnvironment wizardStep = iota
	stepDatabases
	stepTools
	stepCredentials
	stepDone
)

const splunkLicenceKey = "__SPLUNK_LICENSE_FILE__"

type choice struct {
	label, id string
	on        bool
}

type credItem struct {
	Key         string   `json:"key"`
	Label       string   `json:"label"`
	Description string   `json:"description"`
	Help        string   `json:"help"`
	Configured  bool     `json:"configured"`
	Value       string   `json:"value"`
	Secret      bool     `json:"secret"`
	Databases   []string `json:"databases"`
	Tools       []string `json:"tools"`
}

type wizardState struct {
	step       wizardStep
	databases  []choice
	tools      []choice
	cursor     int
	all        []credItem // as returned by the API for the scope
	splunkHelp string
	loading    bool
	loadErr    string
	editing    bool
	input      []rune
	message    string // result of the last save
	messageOK  bool
}

type credsLoadedMsg struct {
	items      []credItem
	splunkHelp string
	err        error
}

type credSavedMsg struct {
	key, reason string
	ok          bool
}

var (
	styleCursor = lg.NewStyle().Bold(true).Foreground(lg.Color("#00FF00"))
	styleOK     = lg.NewStyle().Foreground(lg.Color("#00FF00"))
	styleMiss   = lg.NewStyle().Foreground(lg.Color("#FFAF00"))
	styleErr    = lg.NewStyle().Foreground(lg.Color("#FF5F5F"))
)

func apiBase() string {
	if v := strings.TrimRight(strings.TrimSpace(os.Getenv("DBPLAT_API_URL")), "/"); v != "" {
		return v
	}
	return "http://127.0.0.1:8080"
}

var apiClient = &http.Client{Timeout: 60 * time.Second}

func newWizardState() wizardState {
	return wizardState{
		databases: []choice{{"MySQL (Percona XtraDB Cluster)", "mysql", false}, {"PostgreSQL (CloudNativePG)", "postgres", false},
			{"MongoDB (Percona Server for MongoDB)", "mongodb", false}, {"Sybase (SAP ASE)", "sybase", false}},
	}
}

func toolChoices(scope string) []choice {
	t := []choice{{"PMM", "pmm", false}, {"New Relic", "newrelic", false}, {"Splunk", "splunk", false}}
	if scope == "aws" {
		t = append(t, choice{"CloudWatch", "cloudwatch", false})
	}
	return t
}

// scopeOf is the platform scope of the chosen environment tile.
func (m model) scopeOf() string {
	if i := providerIndexOK(m.currentPlatform); i >= 0 {
		return strings.ToLower(m.providers[i])
	}
	return ""
}

func selectedIDs(cs []choice) []string {
	var out []string
	for _, c := range cs {
		if c.on {
			out = append(out, c.id)
		}
	}
	return out
}

func selectedLabels(cs []choice) string {
	var out []string
	for _, c := range cs {
		if c.on {
			out = append(out, strings.SplitN(c.label, " (", 2)[0])
		}
	}
	if len(out) == 0 {
		return "none"
	}
	return strings.Join(out, ", ")
}

func overlaps(a, b []string) bool {
	for _, x := range a {
		for _, y := range b {
			if x == y {
				return true
			}
		}
	}
	return false
}

// visibleCredentials applies the same rule as the ADMIN panel: a credential
// shows when its databases and tools (if it has any) match the selection.
func (w wizardState) visibleCredentials() []credItem {
	dbs, tools := selectedIDs(w.databases), selectedIDs(w.tools)
	var out []credItem
	for _, c := range w.all {
		if len(c.Databases) > 0 && !overlaps(c.Databases, dbs) {
			continue
		}
		if len(c.Tools) > 0 && !overlaps(c.Tools, tools) {
			continue
		}
		out = append(out, c)
	}
	if overlaps(tools, []string{"splunk"}) {
		out = append(out, credItem{Key: splunkLicenceKey, Label: "Splunk licence file (.lic, optional)",
			Description: "Path to your Splunk Enterprise licence file.", Help: w.splunkHelp})
	}
	return out
}

func loadCredentials(scope string) tea.Cmd {
	return func() tea.Msg {
		resp, err := apiClient.Get(apiBase() + "/api/v1/admin/credentials?scope=" + url.QueryEscape(scope))
		if err != nil {
			return credsLoadedMsg{err: err}
		}
		defer resp.Body.Close()
		var out struct {
			Credentials []credItem `json:"credentials"`
			SplunkHelp  string     `json:"splunk_license_help"`
		}
		if resp.StatusCode != http.StatusOK {
			return credsLoadedMsg{err: fmt.Errorf("platform answered %s", resp.Status)}
		}
		if err := json.NewDecoder(resp.Body).Decode(&out); err != nil {
			return credsLoadedMsg{err: err}
		}
		return credsLoadedMsg{items: out.Credentials, splunkHelp: out.SplunkHelp}
	}
}

func saveCredential(key, value string) tea.Cmd {
	return func() tea.Msg {
		body, _ := json.Marshal(map[string]string{"key": key, "value": value})
		resp, err := apiClient.Post(apiBase()+"/api/v1/admin/credentials", "application/json", bytes.NewReader(body))
		if err != nil {
			return credSavedMsg{key: key, reason: "platform not reachable: " + err.Error()}
		}
		return decodeSave(key, resp)
	}
}

func uploadLicence(path string) tea.Cmd {
	return func() tea.Msg {
		if strings.HasPrefix(path, "~/") {
			if home, err := os.UserHomeDir(); err == nil {
				path = filepath.Join(home, path[2:])
			}
		}
		data, err := os.ReadFile(path)
		if err != nil {
			return credSavedMsg{key: splunkLicenceKey, reason: "cannot read the file: " + err.Error()}
		}
		var buf bytes.Buffer
		mw := multipart.NewWriter(&buf)
		fw, _ := mw.CreateFormFile("file", filepath.Base(path))
		fw.Write(data)
		mw.Close()
		resp, err := apiClient.Post(apiBase()+"/api/v1/admin/credentials/splunk-license", mw.FormDataContentType(), &buf)
		if err != nil {
			return credSavedMsg{key: splunkLicenceKey, reason: "platform not reachable: " + err.Error()}
		}
		return decodeSave(splunkLicenceKey, resp)
	}
}

func decodeSave(key string, resp *http.Response) credSavedMsg {
	defer resp.Body.Close()
	raw, _ := io.ReadAll(io.LimitReader(resp.Body, 64*1024))
	var out struct {
		Success bool   `json:"success"`
		Reason  string `json:"reason"`
		Error   string `json:"error"`
	}
	if err := json.Unmarshal(raw, &out); err != nil {
		return credSavedMsg{key: key, reason: "unexpected answer: " + resp.Status}
	}
	reason := out.Reason
	if reason == "" {
		reason = out.Error
	}
	return credSavedMsg{key: key, ok: out.Success, reason: reason}
}

// wizardUpdate handles everything after the environment screen, plus the
// N/Tab key that leaves it. handled=false means: let the environment screen
// handle the message as before.
func (m model) wizardUpdate(msg tea.Msg) (model, tea.Cmd, bool) {
	w := &m.wiz
	switch msg := msg.(type) {
	case credsLoadedMsg:
		w.loading = false
		if msg.err != nil {
			w.loadErr = msg.err.Error()
			return m, nil, true
		}
		w.loadErr, w.all, w.splunkHelp = "", msg.items, msg.splunkHelp
		if n := len(w.visibleCredentials()); w.cursor >= n {
			w.cursor = 0
		}
		return m, nil, true

	case credSavedMsg:
		w.message, w.messageOK = msg.reason, msg.ok
		if msg.ok && w.message == "" {
			w.message = "saved"
		}
		if msg.ok {
			w.loading = true
			return m, loadCredentials(m.scopeOf()), true
		}
		return m, nil, true

	case tea.PasteMsg:
		if w.step == stepCredentials && w.editing {
			w.input = append(w.input, []rune(strings.TrimRight(msg.Content, "\r\n"))...)
			return m, nil, true
		}
		return m, nil, w.step != stepEnvironment

	case tea.KeyMsg:
		key := msg.String()
		if w.step == stepEnvironment {
			// Enter on the tile that is already chosen (and aligned) continues,
			// so the whole wizard works with just the arrows and Enter.
			again := key == "enter" && m.currentPlatform != notSelected &&
				providerIndexOK(m.currentPlatform) == m.activeProvider && !m.driftBlocked
			if key == "n" || key == "tab" || again {
				if m.currentPlatform == notSelected {
					return m, nil, true // nothing chosen yet: the screen already says so
				}
				w.step, w.cursor = stepDatabases, 0
				if len(w.databases) == 0 {
					m.wiz = newWizardState()
					m.wiz.step = stepDatabases
				}
				return m, nil, true
			}
			return m, nil, false
		}
		if w.step == stepCredentials && w.editing {
			return m.editKey(msg), m.editCmd(msg), true
		}
		if key == "q" || key == "Q" || key == "ctrl+c" {
			m.quitting = true
			return m, tea.Quit, true
		}
		switch w.step {
		case stepDatabases, stepTools:
			list := &w.databases
			if w.step == stepTools {
				list = &w.tools
			}
			switch key {
			case "up", "k":
				if w.cursor > 0 {
					w.cursor--
				}
			case "down", "j":
				if w.cursor < len(*list) { // last position = the Continue row
					w.cursor++
				}
			case "space", " ":
				if w.cursor < len(*list) {
					(*list)[w.cursor].on = !(*list)[w.cursor].on
				}
			case "a", "A":
				allOn := len(selectedIDs(*list)) == len(*list)
				for i := range *list {
					(*list)[i].on = !allOn
				}
			case "esc", "b", "shift+tab":
				if w.step == stepTools {
					w.step, w.cursor = stepDatabases, 0
				} else {
					w.step = stepEnvironment
				}
			case "enter", "n", "tab":
				if key == "enter" && w.cursor < len(*list) {
					(*list)[w.cursor].on = !(*list)[w.cursor].on // Enter ticks; Continue row moves on
					return m, nil, true
				}
				if problem := selectionProblem(w.step, w.databases, w.tools); problem != "" {
					w.message, w.messageOK = problem, false
					return m, nil, true
				}
				w.message = ""
				w.cursor = 0
				if w.step == stepDatabases {
					w.step = stepTools
					if len(w.tools) == 0 || (m.scopeOf() == "aws") != (len(w.tools) == 4) {
						w.tools = toolChoices(m.scopeOf())
					}
					return m, nil, true
				}
				w.step, w.loading, w.message = stepCredentials, true, ""
				return m, loadCredentials(m.scopeOf()), true
			}
			return m, nil, true

		case stepCredentials:
			items := w.visibleCredentials()
			switch key {
			case "up", "k":
				if w.cursor > 0 {
					w.cursor--
				}
			case "down", "j":
				if w.cursor < len(items) { // last position = the Continue row
					w.cursor++
				}
			case "enter":
				if w.cursor >= len(items) {
					if problem := w.missingToolCredentials(); problem != "" {
						w.message, w.messageOK = problem, false
					} else {
						w.step = stepDone
					}
				} else if w.loadErr == "" {
					w.editing, w.input, w.message = true, nil, ""
				}
			case "r", "R":
				w.loading = true
				return m, loadCredentials(m.scopeOf()), true
			case "esc", "b", "shift+tab":
				w.step, w.cursor = stepTools, 0
			case "n", "tab":
				if problem := w.missingToolCredentials(); problem != "" {
					w.message, w.messageOK = problem, false
				} else {
					w.step = stepDone
				}
			}
			return m, nil, true

		case stepDone:
			if key == "esc" || key == "b" || key == "shift+tab" {
				w.step = stepCredentials
			}
			if key == "enter" {
				writeSetupResult(m.scopeOf())
				m.quitting = true
				return m, tea.Quit, true
			}
			return m, nil, true
		}
	}
	return m, nil, w.step != stepEnvironment
}

// editKey updates the text being typed; editCmd sends it on Enter.
func (m model) editKey(msg tea.KeyMsg) model {
	w := &m.wiz
	switch msg.String() {
	case "esc":
		w.editing, w.input = false, nil
	case "enter":
		w.editing = false
	case "backspace":
		if len(w.input) > 0 {
			w.input = w.input[:len(w.input)-1]
		}
	case "ctrl+u":
		w.input = nil
	default:
		if k, ok := msg.(tea.KeyPressMsg); ok && k.Text != "" {
			w.input = append(w.input, []rune(k.Text)...)
		}
	}
	return m
}

func (m model) editCmd(msg tea.KeyMsg) tea.Cmd {
	w := m.wiz
	if msg.String() != "enter" {
		return nil
	}
	items := w.visibleCredentials()
	value := strings.TrimSpace(string(w.input))
	if w.cursor >= len(items) || value == "" {
		return nil
	}
	if items[w.cursor].Key == splunkLicenceKey {
		return uploadLicence(value)
	}
	return saveCredential(items[w.cursor].Key, value)
}

// continueRow is the last row of every list: Enter on it moves to the next step.
func continueRow(selected bool) string {
	if selected {
		return styleCursor.Render("› Continue →") + "\n"
	}
	return styleInfo.Render("  Continue →") + "\n"
}

func (m model) wizardView() (tea.View, bool) {
	w := m.wiz
	if w.step == stepEnvironment {
		return tea.View{}, false
	}
	var b strings.Builder
	b.WriteString(styleTitle.Render("DATABASE ASSESSMENT PLATFORM — SETUP"))
	b.WriteString("\n")
	steps := []string{"Environment", "Databases", "Monitoring", "Credentials", "Summary"}
	for i, s := range steps {
		if i > 0 {
			b.WriteString(styleInfo.Render(" > "))
		}
		if wizardStep(i) == w.step {
			b.WriteString(styleValue.Render(s))
		} else {
			b.WriteString(styleInfo.Render(s))
		}
	}
	b.WriteString("\n")
	footer := ""

	switch w.step {
	case stepDatabases, stepTools:
		list, title := w.databases, "DATABASES -- which will you assess?"
		if w.step == stepTools {
			list, title = w.tools, "MONITORING -- which tools will you use?"
		}
		b.WriteString(styleSection.Render(title))
		b.WriteString("\n")
		for i, c := range list {
			box := "[ ]"
			if c.on {
				box = "[x]"
			}
			line := box + " " + c.label
			if i == w.cursor {
				b.WriteString(styleCursor.Render("› " + line))
			} else {
				b.WriteString("  " + line)
			}
			b.WriteString("\n")
		}
		b.WriteString(continueRow(w.cursor == len(list)))
		if w.step == stepTools && overlaps(selectedIDs(w.databases), []string{"mysql"}) {
			b.WriteString(styleInfo.Render("MySQL is deployed with PMM.") + "\n")
		}
		if w.message != "" {
			b.WriteString("\n" + styleErr.Render("✗ "+w.message) + "\n")
		}
		footer = "↑/↓ Move    Enter Tick / Continue    A All    Esc Back    Q Quit"

	case stepCredentials:
		b.WriteString(styleSection.Render(fmt.Sprintf("CREDENTIALS -- %s · %s · %s",
			m.scopeOf(), selectedLabels(w.databases), selectedLabels(w.tools))))
		b.WriteString("\n")
		items := w.visibleCredentials()
		switch {
		case w.loading && len(w.all) == 0:
			b.WriteString(styleInfo.Render("Loading from the platform..."))
			b.WriteString("\n")
		case w.loadErr != "":
			b.WriteString(styleErr.Render("Cannot reach the platform at " + apiBase() + "."))
			b.WriteString("\n")
			b.WriteString(styleInfo.Render("Start it in another Terminal, then press R:"))
			b.WriteString("\n  bash scripts/runtime/manage-stack.sh full\n")
		case len(items) == 0:
			b.WriteString(styleInfo.Render("Nothing to enter for this selection."))
			b.WriteString("\n")
		}
		if w.loadErr == "" {
			for i, c := range items {
				mark, state := styleMiss.Render("✗"), styleMiss.Render("not set")
				if c.Configured {
					mark, state = styleOK.Render("✓"), styleOK.Render("configured")
				}
				if c.Key == splunkLicenceKey {
					mark, state = styleInfo.Render("•"), styleInfo.Render("optional")
				}
				if note, ok := createdByPlatform[c.Key]; ok && !c.Configured {
					mark, state = styleInfo.Render("•"), styleInfo.Render(note)
				}
				label := fmt.Sprintf("%-38s", c.Label)
				if i == w.cursor {
					b.WriteString(styleCursor.Render("› ") + mark + " " + styleCursor.Render(label) + " " + state)
				} else {
					b.WriteString("  " + mark + " " + label + " " + state)
				}
				b.WriteString("\n")
			}
			b.WriteString(continueRow(w.cursor == len(items)))
			if w.cursor < len(items) {
				c := items[w.cursor]
				b.WriteString("\n")
				b.WriteString(styleInfo.Render(c.Description))
				b.WriteString("\n")
				if c.Help != "" {
					b.WriteString(styleInfo.Render("Where to find it: " + c.Help))
					b.WriteString("\n")
				}
				if w.editing {
					shown := string(w.input)
					if c.Secret {
						shown = strings.Repeat("•", len(w.input))
					}
					b.WriteString("\n" + styleValue.Render(c.Label+": ") + shown + "▏\n")
					footer = "Type or paste (Cmd+V)    Enter Save    Esc Cancel    Ctrl+U Clear"
				}
			}
			if w.message != "" {
				if w.messageOK {
					b.WriteString("\n" + styleOK.Render("✓ "+w.message) + "\n")
				} else {
					b.WriteString("\n" + styleErr.Render("✗ "+w.message) + "\n")
				}
			}
		}
		if footer == "" {
			footer = "↑/↓ Move    Enter Edit / Continue    R Reload    Esc Back    Q Quit"
		}

	case stepDone:
		b.WriteString(styleSection.Render("SUMMARY"))
		b.WriteString("\n")
		fmt.Fprintf(&b, "%s %s\n", styleInfo.Render("Environment :"), styleValue.Render(m.providers[providerIndexOK(m.currentPlatform)]))
		fmt.Fprintf(&b, "%s %s\n", styleInfo.Render("Databases   :"), styleValue.Render(selectedLabels(w.databases)))
		fmt.Fprintf(&b, "%s %s\n", styleInfo.Render("Monitoring  :"), styleValue.Render(selectedLabels(w.tools)))
		var missing, later []string
		total, done := 0, 0
		for _, c := range w.visibleCredentials() {
			if c.Key == splunkLicenceKey {
				continue
			}
			if note, auto := createdByPlatform[c.Key]; auto && !c.Configured {
				later = append(later, c.Label+" -- "+note)
				continue
			}
			total++
			if c.Configured {
				done++
			} else {
				missing = append(missing, c.Label)
			}
		}
		sort.Strings(missing)
		fmt.Fprintf(&b, "%s %s\n", styleInfo.Render("Credentials :"), styleValue.Render(fmt.Sprintf("%d of %d set", done, total)))
		if len(missing) > 0 {
			b.WriteString(styleMiss.Render("Still missing: "+strings.Join(missing, ", ")) + "\n")
			b.WriteString(styleInfo.Render("Add them later in the web UI: ADMIN (same store).") + "\n")
		} else if w.loadErr == "" {
			b.WriteString(styleOK.Render("✓ Everything needed is set.") + "\n")
		}
		for _, l := range later {
			b.WriteString(styleInfo.Render("Later: "+l) + "\n")
		}
		b.WriteString("\n" + styleValue.Render("Next: open http://localhost:5173 and use DEPLOY.") + "\n")
		footer = "Enter Finish    Esc Back"
	}

	b.WriteString("\n")
	b.WriteString(styleFooter.Render(footer))
	b.WriteString("\n")
	v := tea.NewView(b.String())
	v.AltScreen = true
	return v, true
}

// selectionProblem enforces the setup rules: at least one database, and every
// database is deployed with a monitoring tool -- MySQL always with PMM (the
// Percona operator runs a PMM agent next to every MySQL pod).
func selectionProblem(step wizardStep, dbs, tools []choice) string {
	switch step {
	case stepDatabases:
		if len(selectedIDs(dbs)) == 0 {
			return "Pick at least one database."
		}
	case stepTools:
		t := selectedIDs(tools)
		if len(t) == 0 {
			return "Pick at least one monitoring tool -- every database is deployed with one."
		}
		if overlaps(selectedIDs(dbs), []string{"mysql"}) && !overlaps(t, []string{"pmm"}) {
			return "MySQL is deployed with PMM -- tick PMM (other tools can be added too)."
		}
	}
	return ""
}

// createdByPlatform lists tool credentials the platform creates by itself;
// setup shows them but does not ask for them.
//
// The PMM token can only be created in PMM after PMM DEPLOY, so setup cannot
// ask for it on a fresh machine; the summary lists it under "Later:".
var createdByPlatform = map[string]string{
	"PMM_SERVER_TOKEN": "after PMM DEPLOY (create it in PMM)",
}

// missingToolCredentials: every monitoring tool you chose needs its licence or
// token before setup finishes (the Splunk licence FILE stays optional).
func (w wizardState) missingToolCredentials() string {
	if w.loadErr != "" {
		return "The platform is not reachable, so nothing can be saved -- start it, then press R."
	}
	var missing []string
	for _, c := range w.visibleCredentials() {
		if len(c.Tools) == 0 || c.Configured || c.Key == splunkLicenceKey {
			continue
		}
		if _, auto := createdByPlatform[c.Key]; auto {
			continue
		}
		missing = append(missing, c.Label)
	}
	if len(missing) == 0 {
		return ""
	}
	sort.Strings(missing)
	return "Needed for the monitoring tools you chose: " + strings.Join(missing, ", ")
}

// writeSetupResult tells setup.sh which environment was chosen, so that for a
// cloud it can connect the CLI and check it is ready to deploy (cloud_login.sh).
func writeSetupResult(scope string) {
	if p := os.Getenv("DBPLAT_SETUP_RESULT"); p != "" && scope != "" {
		_ = os.WriteFile(p, []byte(scope+"\n"), 0o600)
	}
}
