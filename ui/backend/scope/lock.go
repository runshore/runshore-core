package scope

import "sync"

var (
	globalLock sync.RWMutex
)

func Lock() {
	globalLock.Lock()
}

func Unlock() {
	globalLock.Unlock()
}

func RLock() {
	globalLock.RLock()
}

func RUnlock() {
	globalLock.RUnlock()
}
