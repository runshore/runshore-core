package routes

import "github.com/gin-gonic/gin"

// Router provides a thin wrapper around a Gin engine and centralises
// route registration.
type Router struct {
	engine *gin.Engine
}

// New creates a new Router.
func New(engine *gin.Engine) *Router {
	return &Router{
		engine: engine,
	}
}

// Register invokes a route registration function.
func (r *Router) Register(register func(*gin.Engine)) {
	register(r.engine)
}

// Engine returns the underlying Gin engine.
func (r *Router) Engine() *gin.Engine {
	return r.engine
}
