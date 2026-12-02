package routes

// db_permissions.go (runshore2-permissions): who owns a database decides what
// RunShore may do to it. Checked in the backend on every database action, never
// only in the screen. Anything not listed here is refused (deny by default).
//
//	owner     context  allowed
//	customer  LIVE     read-only: test, register, unregister, discover, activity, assess, monitor
//	runshore  DEMO     the above plus workload, failover, pitr, deploy, destroy
//	inhouse   INHOUSE  the read-only set plus import and drop of its own restored copies (runshore-workspace-scope)
//
// The environment (production, staging, test, development) is a label for reports
// only: it never unlocks an action. A customer's test database stays read-only.
// The owner is set when a database is added and cannot be changed by an edit.

const (
	OwnerCustomer = "customer"
	OwnerRunShore = "runshore"
	OwnerInhouse  = "inhouse"
)

// dbOwners maps each owner to the context shown on screen and in reports.
var dbOwners = map[string]string{OwnerCustomer: "LIVE", OwnerRunShore: "DEMO", OwnerInhouse: "INHOUSE"}

// dbEnvironments are the allowed environment labels ("" = not stated).
var dbEnvironments = map[string]bool{"": true, "production": true, "staging": true, "test": true, "development": true}

var dbReadOnlyActions = []string{"test", "register", "unregister", "discover", "activity", "assess", "monitor"}
var dbDemoOnlyActions = []string{"workload", "failover", "pitr", "deploy", "destroy"}
var dbInhouseOnlyActions = []string{"import", "drop"}

// dbActionsByOwner is the complete permission table.
var dbActionsByOwner = func() map[string]map[string]bool {
	t := map[string]map[string]bool{OwnerCustomer: {}, OwnerRunShore: {}, OwnerInhouse: {}}
	for _, a := range dbReadOnlyActions {
		t[OwnerCustomer][a] = true
		t[OwnerRunShore][a] = true
		t[OwnerInhouse][a] = true
	}
	for _, a := range dbInhouseOnlyActions {
		t[OwnerInhouse][a] = true
	}
	for _, a := range dbDemoOnlyActions {
		t[OwnerRunShore][a] = true
	}
	return t
}()

// normaliseDBOwner reads records saved before owners existed as customer-owned
// (the safe default: read-only).
func normaliseDBOwner(owner string) string {
	if owner == "" {
		return OwnerCustomer
	}
	return owner
}

// dbActionAllowed reports whether action may run on a database with this owner.
// Unknown owners and unknown actions are refused.
func dbActionAllowed(owner, action string) bool {
	return dbActionsByOwner[normaliseDBOwner(owner)][action]
}

// dbContext is "LIVE" for customer databases, "DEMO" for RunShore's own, "" if unknown.
func dbContext(owner string) string {
	return dbOwners[normaliseDBOwner(owner)]
}

// dbActionRefusal is the plain-language reason shown when an action is refused.
func dbActionRefusal(owner, action string) string {
	switch normaliseDBOwner(owner) {
	case OwnerCustomer:
		return "'" + action + "' is not allowed on a customer database (LIVE): RunShore only observes customer databases and never changes them."
	case OwnerRunShore:
		return "'" + action + "' is not a RunShore action."
	case OwnerInhouse:
		return "'" + action + "' is not allowed on an Inhouse database (INHOUSE): only the read-only actions, import and drop are."
	}
	return "This database has an unknown owner ('" + owner + "'), so every action is refused."
}
