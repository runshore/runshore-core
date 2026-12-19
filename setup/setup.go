package main

import (
	"fmt"
	"os"
	"strings"

	tea "charm.land/bubbletea/v2"
	lg "charm.land/lipgloss/v2"
)

const (
	notConfigured = "not configured"
	notSelected   = "not selected"
)

const (
	providerDocker     = "Docker"
	providerKubernetes = "Kubernetes"
	providerAWS        = "AWS"
	providerAzure      = "Azure"
	providerGCP        = "GCP"
)

var (
	styleTitle = lg.NewStyle().
			Bold(true).
			Foreground(lg.Color("#00F5FF")).
			Border(lg.NormalBorder()).
			Padding(0, 2)

	styleSection = lg.NewStyle().
			Bold(true).
			Foreground(lg.Color("#00F5FF")).
			MarginTop(1)

	styleSelectedTile = lg.NewStyle().
				Bold(true).
				Foreground(lg.Color("#00FF00")).
				Border(lg.DoubleBorder()).
				BorderForeground(lg.Color("#00FF00")).
				Width(18).
				Height(3).
				Align(lg.Center).
				Padding(0, 1).
				MarginRight(1)

	styleUnselectedTile = lg.NewStyle().
				Foreground(lg.Color("#FFFFFF")).
				Border(lg.RoundedBorder()).
				BorderForeground(lg.Color("#7F7F7F")).
				Width(18).
				Height(3).
				Align(lg.Center).
				Padding(0, 1).
				MarginRight(1)

	styleInfo = lg.NewStyle().
			Foreground(lg.Color("#A0A0A0"))

	styleValue = lg.NewStyle().
			Bold(true)

	styleReady = lg.NewStyle().
			Bold(true).
			Foreground(lg.Color("#00FF00")).
			Border(lg.RoundedBorder()).
			BorderForeground(lg.Color("#00FF00")).
			Padding(0, 2)

	styleBlocked = lg.NewStyle().
			Bold(true).
			Foreground(lg.Color("#FF0000")).
			Border(lg.ThickBorder()).
			BorderForeground(lg.Color("#FF0000")).
			Padding(0, 2)

	styleFooter = lg.NewStyle().
			Italic(true).
			Foreground(lg.Color("#808080"))
)

type model struct {
	providers       []string
	activeProvider  int
	persistedScope  string
	currentPlatform string
	driftBlocked    bool
	quitting        bool
	width           int
	height          int
	wiz             wizardState
}

func initialModel() model {
	persistedScope := "" // no scope is passed in; the platform scope is set in the web UI
	currentPlatform := strings.TrimSpace(strings.ToLower(os.Getenv("PLATFORM_TYPE")))

	if persistedScope == "" {
		persistedScope = notConfigured
	}

	if currentPlatform == "" || providerIndexOK(currentPlatform) < 0 {
		currentPlatform = notSelected
	} else {
		_, currentPlatform = platformIdentity(currentPlatform)
	}

	driftBlocked := false

	if persistedScope != notConfigured && currentPlatform != notSelected {
		_, expectedPlatform := platformIdentity(persistedScope)
		driftBlocked = !strings.EqualFold(expectedPlatform, currentPlatform)
	}

	return model{
		// The Docker scope is kept in the platform code but hidden everywhere
		// (UI scope bar and here); local = Kubernetes (K3s/containerd on Linux, WSL 2 and the macOS Lima guest).
		providers: []string{
			providerKubernetes,
			providerAWS,
			providerAzure,
			providerGCP,
		},
		activeProvider:  startIndex(currentPlatform, persistedScope),
		persistedScope:  persistedScope,
		currentPlatform: currentPlatform,
		driftBlocked:    driftBlocked,
	}
}

// environmentColumns keeps the tile layout usable in narrower terminals.
// The same value is used by rendering and keyboard navigation.
func (m model) environmentColumns() int {
	switch {
	case m.width <= 0 || m.width >= 76:
		return 3
	case m.width >= 49:
		return 2
	default:
		return 1
	}
}

func (m model) Init() tea.Cmd {
	return nil
}

func (m model) Update(msg tea.Msg) (tea.Model, tea.Cmd) {
	if next, cmd, handled := m.wizardUpdate(msg); handled {
		return next, cmd
	}

	switch msg := msg.(type) {
	case tea.KeyMsg:
		columns := m.environmentColumns()

		switch msg.String() {
		case "q", "Q", "esc", "ctrl+c":
			m.quitting = true
			return m, tea.Quit

		case "left", "h":
			m.activeProvider = moveSelection2D(
				m.activeProvider, -1, 0, columns, len(m.providers),
			)

		case "right", "l":
			m.activeProvider = moveSelection2D(
				m.activeProvider, 1, 0, columns, len(m.providers),
			)

		case "up", "k":
			m.activeProvider = moveSelection2D(
				m.activeProvider, 0, -1, columns, len(m.providers),
			)

		case "down", "j":
			m.activeProvider = moveSelection2D(
				m.activeProvider, 0, 1, columns, len(m.providers),
			)

		case "enter":
			m.applySelection()
		}

	case tea.WindowSizeMsg:
		m.width = msg.Width
		m.height = msg.Height
	}

	return m, nil
}

func (m *model) applySelection() {
	if m.activeProvider < 0 || m.activeProvider >= len(m.providers) {
		return
	}

	_, selected := platformIdentity(m.providers[m.activeProvider])
	m.currentPlatform = selected

	if m.persistedScope == notConfigured {
		m.driftBlocked = false
		return
	}

	_, expectedPlatform := platformIdentity(m.persistedScope)
	m.driftBlocked = !strings.EqualFold(expectedPlatform, selected)
}

func (m model) View() tea.View {
	if m.quitting {
		return tea.NewView("\nSetup application terminated cleanly.\n\n")
	}

	if v, ok := m.wizardView(); ok {
		return v
	}

	var b strings.Builder

	b.WriteString(styleTitle.Render(
		"DATABASE ASSESSMENT PLATFORM — SETUP",
	))
	b.WriteString("\n")

	b.WriteString(styleSection.Render("ENVIRONMENT"))
	b.WriteString("\n")

	columns := m.environmentColumns()

	for start := 0; start < len(m.providers); start += columns {
		end := start + columns
		if end > len(m.providers) {
			end = len(m.providers)
		}

		tiles := make([]string, 0, end-start)

		for index := start; index < end; index++ {
			provider := m.providers[index]
			label := provider

			if m.currentPlatform != notSelected &&
				providerIndexOK(m.currentPlatform) == index {
				label = "● " + provider
			}

			if index == m.activeProvider {
				tiles = append(tiles, styleSelectedTile.Render(label))
			} else {
				tiles = append(tiles, styleUnselectedTile.Render(label))
			}
		}

		b.WriteString(lg.JoinHorizontal(lg.Top, tiles...))
		b.WriteString("\n")
	}

	b.WriteString(styleSection.Render("CONFIGURATION"))
	b.WriteString("\n")

	platform := m.currentPlatform
	if platform == notSelected {
		platform = "not selected -- move with the arrows, Enter to select"
	} else if i := providerIndexOK(platform); i >= 0 &&
		!strings.EqualFold(m.providers[i], platform) {
		platform = m.providers[i] + " (" + platform + ")"
	}

	b.WriteString(fmt.Sprintf(
		"%s %s\n",
		styleInfo.Render("Platform        :"),
		styleValue.Render(platform),
	))

	b.WriteString(styleSection.Render("READINESS"))
	b.WriteString("\n")

	if m.currentPlatform == notSelected {
		b.WriteString(styleInfo.Render("Select an environment to check readiness."))
	} else if m.driftBlocked {
		blockText := fmt.Sprintf(
			"READINESS: BLOCKED -- configuration drift\nscope    = %s\nplatform = %s",
			m.persistedScope,
			m.currentPlatform,
		)

		b.WriteString(styleBlocked.Render(blockText))
	} else {
		b.WriteString(styleReady.Render(
			"✓ Ready to continue.",
		))
		b.WriteString("\n" + styleValue.Render("Press Enter again to continue →"))
	}

	b.WriteString("\n\n")
	b.WriteString(styleFooter.Render(
		"←/→/↑/↓ or H/J/K/L  Navigate    Enter  Select / Continue    Esc/Q  Exit",
	))
	b.WriteString("\n")

	v := tea.NewView(b.String())
	v.AltScreen = true
	return v
}

func moveSelection2D(current, dx, dy, columns, count int) int {
	if count <= 0 {
		return 0
	}

	if columns <= 0 {
		columns = count
	}

	if current < 0 {
		current = 0
	}
	if current >= count {
		current = count - 1
	}

	row := current / columns
	column := current % columns

	column += dx
	row += dy

	if column < 0 {
		column = 0
	}
	if column >= columns {
		column = columns - 1
	}
	if row < 0 {
		row = 0
	}

	maxRow := (count - 1) / columns
	if row > maxRow {
		row = maxRow
	}

	next := row*columns + column

	if next >= count {
		next = count - 1
	}
	if next < 0 {
		next = 0
	}

	return next
}

func providerIndex(provider string) int {
	switch strings.ToLower(strings.TrimSpace(provider)) {
	case "kubernetes":
		return 0
	case "aws":
		return 1
	case "azure":
		return 2
	case "gcp":
		return 3
	default: // includes the hidden docker scope: first tile (Kubernetes)
		return 0
	}
}

func providerIndexOK(name string) int {
	switch strings.ToLower(strings.TrimSpace(name)) {
	case "kubernetes":
		return 0
	case "aws", "eks":
		return 1
	case "azure", "aks":
		return 2
	case "gcp", "gke":
		return 3
	default: // includes the hidden docker scope: no tile
		return -1
	}
}

func startIndex(currentPlatform, persistedScope string) int {
	if i := providerIndexOK(currentPlatform); i >= 0 {
		return i
	}
	if i := providerIndexOK(persistedScope); i >= 0 {
		return i
	}
	return 0
}

func platformIdentity(scope string) (string, string) {
	switch strings.ToLower(strings.TrimSpace(scope)) {
	case "docker":
		return "local", "docker"
	case "kubernetes":
		return "local", "kubernetes"
	case "aws", "eks":
		return "aws", "eks"
	case "azure", "aks":
		return "azure", "aks"
	case "gcp", "gke":
		return "gcp", "gke"
	default:
		return "local", "docker"
	}
}

func cleanSelectableItems(items []string) []string {
	result := make([]string, 0, len(items))

	for _, item := range items {
		item = strings.TrimSpace(item)
		if item == "" {
			continue
		}
		result = append(result, item)
	}

	return result
}

func isSafeEnvValue(value string) bool {
	if value == "" {
		return false
	}
	if strings.ContainsAny(value, " \t\r\n;=") {
		return false
	}
	return true
}

func main() {
	p := tea.NewProgram(initialModel())

	if _, err := p.Run(); err != nil {
		fmt.Fprintf(os.Stderr, "Setup application error: %v\n", err)
		os.Exit(1)
	}
}
