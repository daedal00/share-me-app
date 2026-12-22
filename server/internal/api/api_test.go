package api

import (
	"context"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/daedal00/share_me/server/internal/extract"
	"github.com/daedal00/share_me/server/internal/store"
)

var quiet = slog.New(slog.NewTextHandler(io.Discard, nil))

// fakeExtractor charges the budget like the real service does for a model call.
type fakeExtractor struct {
	err  error
	free bool
}

func (f fakeExtractor) Extract(_ context.Context, in extract.Input, b extract.Budget) (*extract.ParsedItem, extract.Source, error) {
	if f.err != nil {
		return nil, "", f.err
	}
	source := extract.SourceCache
	if !f.free {
		if _, err := b.Reserve(); err != nil {
			return nil, "", err
		}
		source = extract.SourceModel
	}
	return &extract.ParsedItem{Category: "idea", Title: in.Text, Platform: "text", RawText: in.Text}, source, nil
}

type fakeVerifier struct{}

func (fakeVerifier) AppID(jws string) (string, error) {
	if id, ok := strings.CutPrefix(jws, "app-"); ok {
		return id, nil
	}
	return "", errors.New("bad")
}

func (fakeVerifier) IsPro(jws, appID string) (bool, error) { return jws == "pro-"+appID, nil }

func post(s *Server, body string, headers ...string) *httptest.ResponseRecorder {
	req := httptest.NewRequest("POST", "/v1/extract", strings.NewReader(body))
	for i := 0; i < len(headers); i += 2 {
		req.Header.Set(headers[i], headers[i+1])
	}
	rec := httptest.NewRecorder()
	s.Handler().ServeHTTP(rec, req)
	return rec
}

func TestTokenAndValidation(t *testing.T) {
	s := &Server{Extractor: fakeExtractor{}, Token: "secret", Logger: quiet}
	auth := []string{"Authorization", "Bearer secret"}

	rec := httptest.NewRecorder()
	s.Handler().ServeHTTP(rec, httptest.NewRequest("GET", "/healthz", nil))
	if rec.Code != 200 {
		t.Errorf("healthz = %d", rec.Code)
	}
	for _, h := range [][]string{nil, {"Authorization", "Bearer nope"}, {"X-App-Transaction", "app-1"}} {
		if rec := post(s, `{"text":"hi"}`, h...); rec.Code != http.StatusUnauthorized {
			t.Errorf("%v = %d, want 401", h, rec.Code)
		}
	}
	if rec := post(s, `{"text":"hi"}`, auth...); rec.Code != 200 || !strings.Contains(rec.Body.String(), `"title":"hi"`) {
		t.Errorf("extract = %d %s", rec.Code, rec.Body)
	}
	if rec := post(s, `{"text":"hi","category":"nope"}`, auth...); rec.Code != 400 {
		t.Errorf("bad category = %d", rec.Code)
	}
	if rec := post(s, `not json`, auth...); rec.Code != 400 {
		t.Errorf("bad json = %d", rec.Code)
	}
	s.Extractor = fakeExtractor{err: extract.ErrRefused}
	if rec := post(s, `{"text":"x"}`, auth...); rec.Code != http.StatusUnprocessableEntity {
		t.Errorf("refused = %d", rec.Code)
	}
}

func TestUnconfiguredServerRefusesEveryone(t *testing.T) {
	if rec := post(&Server{Extractor: fakeExtractor{}, Logger: quiet}, `{"text":"hi"}`); rec.Code != http.StatusUnauthorized {
		t.Errorf("got %d, want 401", rec.Code)
	}
}

func TestAllowances(t *testing.T) {
	db, err := store.Open(filepath.Join(t.TempDir(), "db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	now := time.Date(2026, 1, 31, 12, 0, 0, 0, time.UTC)
	s := &Server{Extractor: fakeExtractor{}, Verifier: fakeVerifier{}, Usage: db, Logger: quiet,
		Limits: Limits{FreeMonthly: 1, ProMonthly: 3, Daily: 100}, Now: func() time.Time { return now }}
	free := []string{"X-App-Transaction", "app-1"}

	if rec := post(s, `{"text":"a"}`, free...); rec.Code != 200 || rec.Header().Get("X-ShareMe-Remaining") != "0" {
		t.Fatalf("first = %d, remaining %q", rec.Code, rec.Header().Get("X-ShareMe-Remaining"))
	}
	if rec := post(s, `{"text":"a"}`, free...); rec.Code != 429 || !strings.Contains(rec.Body.String(), "allowance_used") {
		t.Errorf("second = %d %s", rec.Code, rec.Body)
	}
	// Someone else's Pro proof doesn't help; their own does.
	if rec := post(s, `{"text":"a"}`, append(free, "X-Pro-Transaction", "pro-2")...); rec.Code != 429 {
		t.Errorf("borrowed pro = %d", rec.Code)
	}
	if rec := post(s, `{"text":"a"}`, append(free, "X-Pro-Transaction", "pro-1")...); rec.Code != 200 {
		t.Errorf("own pro = %d", rec.Code)
	}
	// Cached answers don't need an allowance.
	s.Extractor = fakeExtractor{free: true}
	if rec := post(s, `{"text":"a"}`, free...); rec.Code != 200 {
		t.Errorf("cached = %d", rec.Code)
	}
	// A new month resets it.
	s.Extractor = fakeExtractor{}
	now = now.AddDate(0, 0, 1)
	if rec := post(s, `{"text":"a"}`, free...); rec.Code != 200 {
		t.Errorf("next month = %d", rec.Code)
	}
}

func TestDailyCeilingDoesNotChargeTheCustomer(t *testing.T) {
	db, err := store.Open(filepath.Join(t.TempDir(), "db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	s := &Server{Extractor: fakeExtractor{}, Verifier: fakeVerifier{}, Usage: db, Logger: quiet,
		Limits: Limits{FreeMonthly: 5, Daily: 1}}
	post(s, `{"text":"a"}`, "X-App-Transaction", "app-1")
	rec := post(s, `{"text":"a"}`, "X-App-Transaction", "app-2")
	if rec.Code != http.StatusServiceUnavailable || rec.Header().Get("X-ShareMe-Remaining") != "5" {
		t.Errorf("got %d, remaining %q", rec.Code, rec.Header().Get("X-ShareMe-Remaining"))
	}
}

func TestRateLimitAndPanic(t *testing.T) {
	s := &Server{Extractor: fakeExtractor{}, Open: true, Logger: quiet, Limits: Limits{PerMinute: 2},
		Now: func() time.Time { return time.Unix(1000, 0) }}
	h := s.Handler()
	code := 0
	for range 3 {
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, httptest.NewRequest("POST", "/v1/extract", strings.NewReader(`{"text":"a"}`)))
		code = rec.Code
	}
	if code != http.StatusTooManyRequests {
		t.Errorf("third request = %d", code)
	}
	s = &Server{Open: true, Logger: quiet} // nil extractor panics
	if rec := post(s, `{"text":"a"}`); rec.Code != http.StatusInternalServerError {
		t.Errorf("panic = %d", rec.Code)
	}
}
