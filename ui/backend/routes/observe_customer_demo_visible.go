package routes

import "database-assessment-platform/state"

// visibleCustomerDBs drops saved demo records (owner RunShore, named demo-<engine>) whose engine is not
// deployed on the active scope right now, so DEMO > Databases lists what is actually there. The record
// stays saved: when the engine is deployed again, the row comes back (press Test: a new cluster has a
// new monitoring account). Customer records are never hidden.
func visibleCustomerDBs(list []customerDB, demos []state.DemoDatabase) []customerDB {
	deployed := map[string]bool{}
	for _, d := range demos {
		deployed[demoDBName(d.Engine)] = true
	}
	out := make([]customerDB, 0, len(list))
	for _, db := range list {
		if db.Owner == OwnerRunShore && isDemoDBName(db.Name) && !deployed[db.Name] {
			continue
		}
		out = append(out, db)
	}
	return out
}
