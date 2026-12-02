package routes

// workspace_scope.go (runshore-workspace-scope, guardrail G2): each workspace sees and acts on its own
// databases only. A request that names its workspace (?workspace=customer|inhouse|demo) is limited to
// databases owned by that workspace; a mismatch is refused and names the owning workspace. Requests
// that name no workspace (scripts, installers) keep the previous behaviour.

import (
	"net/http"
	"strings"

	"github.com/gin-gonic/gin"
)

var workspaceOwners = map[string]string{"customer": OwnerCustomer, "inhouse": OwnerInhouse, "demo": OwnerRunShore}

var ownerWorkspaces = map[string]string{OwnerCustomer: "Customer", OwnerInhouse: "Inhouse", OwnerRunShore: "Demo"}

// requestWorkspace returns the owner the request's workspace stands for ("" when none is named);
// ok is false for an unknown workspace.
func requestWorkspace(c *gin.Context) (string, bool) {
	ws := strings.ToLower(strings.TrimSpace(c.Query("workspace")))
	if ws == "" {
		return "", true
	}
	owner, ok := workspaceOwners[ws]
	return owner, ok
}

// workspaceRefused answers the request and returns true when its workspace may not touch a database
// with this owner.
func workspaceRefused(c *gin.Context, name, owner string) bool {
	ws, ok := requestWorkspace(c)
	if !ok {
		c.JSON(http.StatusBadRequest, gin.H{"error": "Unknown workspace '" + c.Query("workspace") + "'."})
		return true
	}
	owner = normaliseDBOwner(owner)
	if ws == "" || ws == owner {
		return false
	}
	c.JSON(http.StatusForbidden, gin.H{"error": name + " belongs to the " + ownerWorkspaces[owner] + " workspace. Open it there."})
	return true
}

// viewsOwnedBy keeps the databases owned by owner (all of them when owner is "").
func viewsOwnedBy(views []customerDBView, owner string) []customerDBView {
	if owner == "" {
		return views
	}
	out := []customerDBView{}
	for _, v := range views {
		if normaliseDBOwner(v.Owner) == owner {
			out = append(out, v)
		}
	}
	return out
}
