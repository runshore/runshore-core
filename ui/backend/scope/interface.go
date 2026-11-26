package scope

import "database-assessment-platform/model"

type ManagerInterface interface {
	Get() (model.Scope, error)
	Set(provider string) (model.Scope, error)
}

type ServiceInterface interface {
	Current() (model.Scope, error)
	Change(provider string) (model.Scope, error)
}
