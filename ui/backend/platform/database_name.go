package platform

import "strings"

// capitalizeFirst returns the supplied string with its first character
// converted to upper case. It replaces the deprecated strings.Title()
// for the simple single-word labels used by the platform package.
func capitalizeFirst(s string) string {
	if s == "" {
		return s
	}
	return strings.ToUpper(s[:1]) + s[1:]
}

// NormalizeDB converts a database name into the canonical platform
// identifier used throughout the application.
func NormalizeDB(name string) string {
	name = strings.ToLower(strings.TrimSpace(name))

	switch name {
	case "postgresql":
		return "postgres"
	default:
		return name
	}
}
