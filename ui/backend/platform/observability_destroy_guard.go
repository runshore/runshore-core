package platform

// dbplat-obs-destroy-guard: set by the routes package (routes imports
// platform, so platform cannot call routes directly). Returns "" when the
// destroy may run, otherwise the message to show instead.
var ObservabilityDestroyGuard func(target, scope string) string

// dbplat-destroy-unregisters-first: set by the routes package. Returns the command
// DESTROY runs (UNREGISTER of every still-registered database first), or a
// message to show instead (second value) when that is not possible.
var ObservabilityDestroyCommand func(target, scope, destroyCmd string) (string, string)
