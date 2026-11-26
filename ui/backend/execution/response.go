package execution

// Response represents the result of a script execution.
type Response struct {
	Status   string `json:"status"`
	Output   string `json:"output"`
	Duration string `json:"duration,omitempty"`
	Scope    string `json:"scope,omitempty"`
}
