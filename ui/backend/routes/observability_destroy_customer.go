package routes

// runshore-g6-backend (guardrail G6): observability tools belong to the platform. DESTROY of a tool
// is refused, on every scope, while any customer database is registered with it -- the same rule
// the page applies (frontend toolUsers.js). The list cannot be read -> refused, never guessed.

import (
	"fmt"
	"sort"
	"strings"
)

// guardCustomerDBUsers returns the customer databases registered with tool. Replaceable in tests.
var guardCustomerDBUsers = func(tool string) ([]string, error) {
	root, err := customerDBRoot()
	if err != nil {
		return nil, err
	}
	customerDBMu.Lock()
	list, err := loadCustomerDBs(root)
	customerDBMu.Unlock()
	if err != nil {
		return nil, err
	}
	var names []string
	for _, rec := range list {
		if !isDemoDBName(rec.Name) && customerDBRegisteredWith(rec, tool) {
			names = append(names, rec.Name)
		}
	}
	sort.Strings(names)
	return names, nil
}

// customerDBDestroyBlocked returns "" when no customer database uses tool, otherwise the message.
func customerDBDestroyBlocked(tool, toolName string) string {
	users, err := guardCustomerDBUsers(tool)
	if err != nil {
		return fmt.Sprintf("[BLOCKED] Could not read the customer databases, so %s was not destroyed.\n"+
			"Nothing was changed.\nNext: try again.\nSTATUS: ERROR\n", toolName)
	}
	if len(users) == 0 {
		return ""
	}
	return fmt.Sprintf(
		"[BLOCKED] %s still collects from customer databases: %s.\n"+
			"Tools belong to the platform (guardrail G6): unregister those databases first.\n"+
			"Nothing was changed.\n"+
			"Next: Customer -> Databases -> the row's P/N/S squares -> untick %s -> Apply, then DESTROY %s again.\n"+
			"STATUS: ERROR\n",
		toolName, strings.Join(users, ", "), toolName, toolName)
}
