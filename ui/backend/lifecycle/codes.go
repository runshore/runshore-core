package lifecycle

const (
	Success = "DB-0000"

	ResourceAlreadyDeployed  = "DB-1000"
	ResourceAlreadyDestroyed = "DB-1001"
	ResourceAlreadyRunning   = "DB-1002"
	ResourceAlreadyStopped   = "DB-1003"

	DatabaseRequired    = "DB-2000"
	DatabaseNotRunning  = "DB-2001"
	DatabaseNotDeployed = "DB-2002"

	RegistrationRequired = "DB-3000"
	AlreadyRegistered    = "DB-3001"

	AssessmentRunning = "DB-4000"
	AssessmentStopped = "DB-4001"

	DependencyExists = "DB-5000"

	ValidationFailed = "DB-6000"

	RuntimeUnavailable = "DB-8000"

	InternalError = "DB-9000"
)
