package api

import (
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/daedal00/share_me/server/internal/extract"
)

// Without a key nothing may be charged, and the app must hear "not available" rather than "try that again".
func TestAReadThatNeedsAModelWhereThereIsNoneIsNotAvailable(t *testing.T) {
	s, _, used := spendingServer(t, Limits{FreeMonthly: 5, Daily: 3}, nil)
	db := s.Usage.(extract.Cache)
	s.Extractor = extract.NewService(nil, nil, db, 1)
	for range 7 {
		w := post(s, wordyShare, "X-App-Transaction", "app-ann")
		if w.Code != http.StatusServiceUnavailable || !strings.Contains(w.Body.String(), `"code":"unavailable"`) {
			t.Fatalf("%d %s", w.Code, w.Body)
		}
	}
	if month, day := used("ann"); month != 0 || day != 0 {
		t.Errorf("month %d, day %d", month, day)
	}
}

func TestHealthzSaysWhenNothingCanBeSaved(t *testing.T) {
	now := time.Date(2026, 12, 25, 9, 0, 0, 0, time.UTC)
	var full error
	checks := 0
	s := &Server{Logger: quiet, Now: func() time.Time { return now }, CanSave: func() error { checks++; return full }}
	h := s.Handler()
	ask := func(wantCode, wantChecks int) {
		t.Helper()
		for range 100 {
			w := httptest.NewRecorder()
			h.ServeHTTP(w, httptest.NewRequest("GET", "/healthz", nil))
			if w.Code != wantCode || strings.Contains(w.Body.String(), "secret-path") {
				t.Fatalf("%d %s, want %d", w.Code, w.Body, wantCode)
			}
		}
		if checks != wantChecks {
			t.Fatalf("%d checks, want %d", checks, wantChecks)
		}
	}
	ask(http.StatusOK, 1)
	full = errors.New("write /secret-path: no space left on device")
	now = now.Add(59 * time.Second)
	ask(http.StatusOK, 1)
	now = now.Add(time.Second)
	ask(http.StatusServiceUnavailable, 2)
	full = nil
	now = now.Add(time.Minute)
	ask(http.StatusOK, 3)
}
