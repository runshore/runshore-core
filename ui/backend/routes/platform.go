package routes

import (
	"net/http"

	"database-assessment-platform/platform"

	"github.com/gin-gonic/gin"
)

// RegisterPlatform registers platform lifecycle endpoints.
//
// Cloud lifecycle execution is delegated to the platform package, which
// resolves repository-owned provider scripts through cloud_provider.go.
func RegisterPlatform(r *gin.Engine) {

	platformRoutes := r.Group("/api/v1/platforms")

	platformRoutes.POST("/deploy/:platform", func(c *gin.Context) {
		platform.DeployHandler(c)
	})

	platformRoutes.POST("/validate/:platform", func(c *gin.Context) {
		platform.ValidateHandler(c)
	})

	platformRoutes.POST("/destroy/:platform", func(c *gin.Context) {
		platform.DestroyHandler(c)
	})

	// Registration is not implemented by the current platform execution
	// layer. Keep the endpoint explicit rather than routing it through an
	// unrelated platform dispatcher.
	platformRoutes.POST("/register/:platform", func(c *gin.Context) {
		c.JSON(http.StatusNotImplemented, gin.H{
			"status": "error",
			"error":  "platform registration is not implemented",
		})
	})

	platformRoutes.POST("/unregister/:platform", func(c *gin.Context) {
		c.JSON(http.StatusNotImplemented, gin.H{
			"status": "error",
			"error":  "platform unregistration is not implemented",
		})
	})
}
