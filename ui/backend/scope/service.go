package scope

import "database-assessment-platform/model"

type Service struct {
	manager ManagerInterface
}

func NewService() (*Service, error) {
	manager, err := New()
	if err != nil {
		return nil, err
	}

	return &Service{
		manager: manager,
	}, nil
}

func NewServiceWithManager(manager ManagerInterface) *Service {
	return &Service{
		manager: manager,
	}
}

func (s *Service) Current() (model.Scope, error) {
	return s.manager.Get()
}

func (s *Service) Change(provider string) (model.Scope, error) {
	return s.manager.Set(provider)
}
