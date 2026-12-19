package execution

// Request represents a script execution request.
type Request struct {
	Script string `json:"script"`
	Action string `json:"action,omitempty"`
	Target string `json:"target,omitempty"`
	Scope  string `json:"scope,omitempty"`
}
