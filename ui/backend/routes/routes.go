package routes

import "github.com/gin-gonic/gin"

// Registrar represents a function that registers one or more routes.
type Registrar func(*gin.Engine)

// Register executes each supplied registrar against the supplied Gin engine.
func Register(r *gin.Engine, registrars ...Registrar) {
	for _, register := range registrars {
		register(r)
	}
}
