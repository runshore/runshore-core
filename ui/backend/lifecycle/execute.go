package lifecycle

import (
	"net/http"

	"database-assessment-platform/execution"

	"github.com/gin-gonic/gin"
)

func Execute(
	c *gin.Context,
	req LifecycleRequest,
	script string,
) {

	state, err := Discover(req)
	if err != nil {
		c.JSON(
			http.StatusInternalServerError,
			gin.H{
				"error": err.Error(),
			},
		)
		return
	}

	switch req.Action {

	case "deploy":
		if state.Running {
			conflict := Error(
				ResourceAlreadyDeployed,
				"Already Deployed",
				req.Platform+" is already running.",
				"Destroy the resource before redeploying.",
			)

			c.JSON(
				http.StatusConflict,
				gin.H{
					"output": conflict.Message,
					"status": conflict,
				},
			)
			return
		}

	case "destroy":
		if !state.Running {
			conflict := Error(
				ResourceAlreadyDestroyed,
				"Already Destroyed",
				req.Platform+" is not currently running.",
				"Nothing to destroy.",
			)

			c.JSON(
				http.StatusConflict,
				gin.H{
					"output": conflict.Message,
					"status": conflict,
				},
			)
			return
		}
	}

	// dbplat-register-async: run in the background exactly like DEPLOY
	// (execution.RunScriptAsync): the request answers at once with an execution id, the UI polls
	// it and shows live output, there is no 5-minute proxy timeout or duplicate run on retry, and
	// the script gets the ADMIN credentials (credentials_env.go) like every other action.
	execution.RunScriptAsync(script, c)
}
