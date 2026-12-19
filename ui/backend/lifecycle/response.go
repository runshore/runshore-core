package lifecycle

type Response struct {
	Success        bool   `json:"success"`
	Status         string `json:"status"`
	Title          string `json:"title"`
	Message        string `json:"message"`
	Recommendation string `json:"recommendation,omitempty"`
}
