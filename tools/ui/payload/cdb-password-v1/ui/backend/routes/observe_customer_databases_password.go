package routes

// runshore-cdb-password-v1 (12 Dec 2026): Change password.
// The customer's monitoring account is the source of truth for its password: the customer changes it
// under their own policy, and the operator types the new one here. RunShore stores it only in its own
// secret file (shared/secrets/runtime/observe/<name>.env, mode 600), never returns it, and never writes
// to the customer's systems. Unlike Edit, this is allowed while the database is registered: the
// observability tools keep their own copy, and the screen offers to register each tool again (after a
// passing Test) so they use the new password too.

import (
	"net/http"
	"os"
	"strings"

	"github.com/gin-gonic/gin"
)

type customerDBPasswordChange struct {
	Password string `json:"password"`
}

// validateCustomerDBNewPassword: an empty password is refused (it used to mean "keep the old one").
func validateCustomerDBNewPassword(p string) string {
	if p == "" {
		return "Enter the new password. RunShore keeps the current one until you do."
	}
	if len(p) > 200 || strings.ContainsAny(p, "\n\r") {
		return "The password must be one line of up to 200 characters."
	}
	return ""
}

// changeCustomerDatabasePasswordHandler stores a new monitoring password for one saved database.
func changeCustomerDatabasePasswordHandler(c *gin.Context) {
	root, err := customerDBRoot()
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "repository root not found"})
		return
	}
	name := c.Param("name")
	var p customerDBPasswordChange
	if err := c.ShouldBindJSON(&p); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "The request could not be read."})
		return
	}
	if problem := validateCustomerDBNewPassword(p.Password); problem != "" {
		c.JSON(http.StatusBadRequest, gin.H{"error": problem})
		return
	}
	customerDBMu.Lock()
	defer customerDBMu.Unlock()
	list, err := loadCustomerDBs(root)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	idx := -1
	for i, db := range list {
		if db.Name == name {
			idx = i
		}
	}
	if idx < 0 {
		c.JSON(http.StatusNotFound, gin.H{"error": "No customer database called " + name + "."})
		return
	}
	if workspaceRefused(c, name, list[idx].Owner) { // runshore-workspace-scope
		return
	}
	if list[idx].Direction != "pull" {
		c.JSON(http.StatusBadRequest, gin.H{"error": "Only databases RunShore connects to have a stored password."})
		return
	}
	if err := writeCustomerDBSecret(root, name, p.Password); err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "Could not store the password: " + err.Error()})
		return
	}
	_ = os.Remove(customerDBLegacySecretPath(root, name))
	list[idx].LastResult = "" // "Not tested" until the Test that follows
	if err := saveCustomerDBs(root, list); err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "Could not save: " + err.Error()})
		return
	}
	c.JSON(http.StatusOK, gin.H{
		"message":  "New password stored for " + name + " in RunShore only (the customer's own systems are not changed). Next: Test.",
		"database": list[idx],
	})
}
