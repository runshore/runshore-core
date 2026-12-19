package lifecycle

func OK(title, message string) Response {
	return Response{
		Success: true,
		Status:  Success,
		Title:   title,
		Message: message,
	}
}

func Error(code, title, message, recommendation string) Response {
	return Response{
		Success:        false,
		Status:         code,
		Title:          title,
		Message:        message,
		Recommendation: recommendation,
	}
}
