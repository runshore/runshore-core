package main

import (
	"database-assessment-platform/ai"
	"database-assessment-platform/discovery"
	"database-assessment-platform/inventory"
	"database-assessment-platform/platform"
	"database-assessment-platform/routes"
	"database-assessment-platform/state"
	"github.com/gin-gonic/gin"
)

// ---------------------------------------------------------------------------
// validPlatforms / validObservabilityTools / validDeployActions /
// validDestroyActions / planStep / executionPlan previously lived here as
// package-level declarations, duplicating what already exists in
// platform.ValidPlatforms, platform.ValidObservabilityTools, and
// platform's own validDeployActions/validDestroyActions/planStep/
// executionPlan (now living in platform/orchestrator.go and
// platform/platform.go). Removed rather than kept as an unused,
// diverging second copy.
// ---------------------------------------------------------------------------

func main() {
	r := gin.Default()

	r.Use(corsMiddleware())

	// TODO: registerSettingsRoutes — this existed in the pre-refactor
	// backend (called from here, alongside the five below) but its
	// definition lived in a sibling file that's no longer present, and no
	// equivalent was found anywhere in the new package tree (checked
	// state/, routes/, and every other package — only a stray
	// data/settings.json file remains, nothing serving it). Left
	// unimplemented rather than guessed at, rather than invent a
	// replacement without knowing what it originally did.

	routes.RegisterAll(r)
	platform.RegisterOrchestrator(r)
	discovery.RegisterRoutes(r)
	state.RegisterRoutes(r)
	inventory.RegisterRoutes(r)
	ai.RegisterRoutes(r) // advisory-only, see ai/

	println("========== REGISTERED ROUTES ==========")

	for _, rt := range r.Routes() {
		println(rt.Method, rt.Path)
	}

	println("=======================================")
	if err := runServer(r); err != nil {
		panic(err)
	}
}
