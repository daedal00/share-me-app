package api

import (
	"net/http"
	"sync"
	"time"
)

// health is the last answer of CanSave. Anyone can call /healthz, so calling it must not make the server work.
type health struct {
	mu     sync.Mutex
	at     time.Time
	failed bool
}

func (s *Server) healthz(w http.ResponseWriter, _ *http.Request) {
	if s.canStillSave() {
		writeJSON(w, http.StatusOK, map[string]string{"status": "ok"})
		return
	}
	writeJSON(w, http.StatusServiceUnavailable, map[string]string{"status": "can't save"})
}

func (s *Server) canStillSave() bool {
	if s.CanSave == nil {
		return true
	}
	s.health.mu.Lock()
	defer s.health.mu.Unlock()
	if now := s.now(); s.health.at.IsZero() || now.Sub(s.health.at) >= time.Minute {
		err := s.CanSave()
		s.health.at, s.health.failed = now, err != nil
		if err != nil {
			s.logger().Error("can't write the data folder", "err", err)
		}
	}
	return !s.health.failed
}
