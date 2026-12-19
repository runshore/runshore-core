package routes

import (
	"net/http"

	"github.com/gin-gonic/gin"
)

// RegisterHealth registers the application's health endpoint.
func RegisterHealth(r *gin.Engine) {

	r.GET("/health", func(c *gin.Context) {

		c.JSON(http.StatusOK, gin.H{
			"status": "ok",
		})
	})
}
