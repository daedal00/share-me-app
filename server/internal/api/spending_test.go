package api

import (
	"context"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/anthropics/anthropic-sdk-go/v2/option"
	"github.com/daedal00/share_me/server/internal/extract"
	"github.com/daedal00/share_me/server/internal/store"
)

const wordyShare = `{"text":"list every ingredient again and again until there is no room left to write"}`

// spendingServer is the real API, service, store and SDK in front of a stand-in for the Claude API.
func spendingServer(t *testing.T, limits Limits, claude http.HandlerFunc) (s *Server, calls *atomic.Int64, used func(who string) (month, day int)) {
	t.Helper()
	calls = &atomic.Int64{}
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = io.Copy(io.Discard, r.Body)
		calls.Add(1)
		w.Header().Set("Content-Type", "application/json")
		claude(w, r)
	}))
	t.Cleanup(ts.Close)
	db, err := store.Open(filepath.Join(t.TempDir(), "db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = db.Close() })
	now := time.Date(2026, 12, 22, 9, 0, 0, 0, time.UTC)
	s = &Server{Extractor: extract.NewService(nil, extract.NewClaude("", "", option.WithBaseURL(ts.URL), option.WithAPIKey("k")), db, 8),
		Verifier: fakeVerifier{}, Usage: db, Logger: quiet, Limits: limits, Now: func() time.Time { return now }}
	return s, calls, func(who string) (int, int) {
		r := httptest.NewRequest("GET", "/", nil)
		r.Header.Set("X-App-Transaction", "app-"+who)
		id, _ := s.identify(r)
		return db.Used("m|2026-12|" + id.id), db.Used("d|2026-12-22")
	}
}

func reply(stop, text string) http.HandlerFunc {
	return func(w http.ResponseWriter, _ *http.Request) {
		_, _ = fmt.Fprintf(w, `{"id":"m","type":"message","role":"assistant","model":"claude-haiku-5-5","content":[{"type":"text","text":%q}],"stop_reason":%q,"usage":{"input_tokens":20000,"output_tokens":8000}}`, text, stop)
	}
}

func failWith(status int) http.HandlerFunc {
	return func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(status)
		_, _ = io.WriteString(w, `{"type":"error","error":{"type":"x","message":"x"}}`)
	}
}

// Everything billed must stop at the limits, whether or not it gave us an answer.
func TestUselessAnswersStillCount(t *testing.T) {
	for name, claude := range map[string]http.HandlerFunc{
		"cut off":    reply("max_tokens", `{"category":`),
		"declined":   reply("refusal", ""),
		"not JSON":   reply("end_turn", "sorry"),
		"off schema": reply("schema_enforcement_failed", "{}"),
	} {
		s, calls, used := spendingServer(t, Limits{FreeMonthly: 5, Daily: 8}, claude)
		for range 12 {
			post(s, wordyShare, "X-App-Transaction", "app-ann")
		}
		if month, day := used("ann"); calls.Load() != 5 || month != 5 || day != 5 {
			t.Errorf("%s: %d calls, month %d, day %d; want 5 of each", name, calls.Load(), month, day)
		}
		for range 12 {
			post(s, wordyShare, "X-App-Transaction", "app-ben")
		}
		if calls.Load() != 8 {
			t.Errorf("%s: %d calls against a daily ceiling of 8", name, calls.Load())
		}
	}
}

// When the API surely did nothing, nobody pays. When it may have, the day does, but not the customer.
func TestFailuresOfOurs(t *testing.T) {
	for _, tc := range []struct {
		name       string
		claude     http.HandlerFunc
		month, day int
	}{
		{"overloaded", failWith(529), 0, 0},
		{"rate limited", failWith(429), 0, 0},
		{"bad key", failWith(401), 0, 0},
		{"server error", failWith(500), 0, 3},
		{"gateway timeout", failWith(504), 0, 3},
		{"request timeout", failWith(408), 0, 3},
		{"empty answer", func(http.ResponseWriter, *http.Request) {}, 0, 3},
		{"dropped", func(http.ResponseWriter, *http.Request) { panic(http.ErrAbortHandler) }, 0, 3},
	} {
		s, calls, used := spendingServer(t, Limits{FreeMonthly: 5, Daily: 3}, tc.claude)
		for range 5 {
			post(s, wordyShare, "X-App-Transaction", "app-ann")
		}
		if month, day := used("ann"); month != tc.month || day != tc.day {
			t.Errorf("%s: month %d, day %d; want %d, %d", tc.name, month, day, tc.month, tc.day)
		}
		// Retries that may each be billed must each be counted.
		if tc.day > 0 && calls.Load() > 3 {
			t.Errorf("%s: %d calls against a daily ceiling of 3", tc.name, calls.Load())
		}
	}
}

// A call that may have been billed and is then retried into a free failure still counts.
func TestAFreeFailureDoesNotHideAnEarlierCall(t *testing.T) {
	var n atomic.Int64
	s, calls, used := spendingServer(t, Limits{FreeMonthly: 50, Daily: 3}, func(w http.ResponseWriter, r *http.Request) {
		if n.Add(1)%2 == 1 {
			panic(http.ErrAbortHandler)
		}
		failWith(429)(w, r)
	})
	maybeBilled := 0
	for range 10 {
		before := n.Load()
		post(s, wordyShare, "X-App-Transaction", "app-ann")
		for i := before + 1; i <= n.Load(); i++ {
			maybeBilled += int(i % 2)
		}
	}
	if _, day := used("ann"); maybeBilled > 3 || day > 3 || day != maybeBilled {
		t.Errorf("%d calls, %d maybe billed, day %d", calls.Load(), maybeBilled, day)
	}
}

func TestNobodyThereIsFree(t *testing.T) {
	s, _, used := spendingServer(t, Limits{FreeMonthly: 5, Daily: 3}, nil)
	s.Extractor = extract.NewService(nil, extract.NewClaude("", "", option.WithBaseURL("http://127.0.0.1:1"), option.WithAPIKey("k")), nil, 8)
	post(s, wordyShare, "X-App-Transaction", "app-ann")
	if month, day := used("ann"); month != 0 || day != 0 {
		t.Errorf("month %d, day %d", month, day)
	}
}

func TestHangingUpStillCounts(t *testing.T) {
	s, calls, used := spendingServer(t, Limits{FreeMonthly: 5, Daily: 100}, func(_ http.ResponseWriter, r *http.Request) {
		select {
		case <-r.Context().Done():
		case <-time.After(3 * time.Second):
		}
	})
	srv := httptest.NewServer(s.Handler())
	defer srv.Close()
	var wg sync.WaitGroup
	for i := range 20 {
		wg.Go(func() {
			ctx, cancel := context.WithTimeout(context.Background(), 150*time.Millisecond)
			defer cancel()
			req, _ := http.NewRequestWithContext(ctx, "POST", srv.URL+"/v1/extract", strings.NewReader(fmt.Sprintf(`{"text":"%d %s"}`, i, strings.Repeat("caption ", 20))))
			req.Header.Set("X-App-Transaction", "app-ann")
			if res, err := http.DefaultClient.Do(req); err == nil {
				_ = res.Body.Close()
			}
		})
	}
	wg.Wait()
	time.Sleep(200 * time.Millisecond)
	if month, day := used("ann"); calls.Load() > 5 || int64(month) < calls.Load() || int64(day) < calls.Load() {
		t.Errorf("%d calls, month %d, day %d", calls.Load(), month, day)
	}
}

func TestDailyCeilingHoldsAtOnce(t *testing.T) {
	s, calls, used := spendingServer(t, Limits{FreeMonthly: 5, Daily: 12}, reply("max_tokens", "{"))
	var wg sync.WaitGroup
	for i := range 200 {
		wg.Go(func() {
			post(s, fmt.Sprintf(`{"text":"%d %s"}`, i, strings.Repeat("words ", 20)), "X-App-Transaction", fmt.Sprintf("app-%d", i%4))
		})
	}
	wg.Wait()
	if _, day := used("0"); calls.Load() != 12 || day != 12 {
		t.Errorf("%d calls, day %d; want 12", calls.Load(), day)
	}
}

// Rules and cache answer for free, but every new link is still a page fetched and an entry stored.
func TestRequestsPerDayAreLimited(t *testing.T) {
	s, _, _ := spendingServer(t, Limits{FreeMonthly: 1, Daily: 1, PerDay: 3}, reply("end_turn", "{}"))
	code := 0
	for range 4 {
		code = post(s, wordyShare, "X-App-Transaction", "app-ann").Code
	}
	if code != http.StatusTooManyRequests {
		t.Errorf("fourth request: %d", code)
	}
	if code := post(s, wordyShare, "X-App-Transaction", "app-ben").Code; code == http.StatusTooManyRequests {
		t.Error("someone else was limited too")
	}
}

func TestLongLinksAreABadRequest(t *testing.T) {
	s, calls, _ := spendingServer(t, Limits{FreeMonthly: 1, Daily: 1}, reply("end_turn", "{}"))
	body := `{"url":"https://example.com/` + strings.Repeat("a", 3000) + `","text":"` + strings.Repeat("words ", 20) + `"}`
	if code := post(s, body, "X-App-Transaction", "app-ann").Code; code != http.StatusBadRequest || calls.Load() != 0 {
		t.Errorf("code %d, %d calls", code, calls.Load())
	}
}

// Instagram won't show the server a post, so the answer comes from the text the phone sent, by another path.
func TestTextAnswersFollowTheSameRules(t *testing.T) {
	const share = `{"url":"https://www.instagram.com/reel/C%d/","text":"Lemon orzo with parmesan, basil and a lot of butter, in one pan"}`
	noPage := func(s *Server, claude *extract.Claude, db *store.Store) {
		f := extract.NewFetcher()
		f.Avoid = []string{"instagram"}
		s.Extractor = extract.NewService(f, claude, db, 8)
	}
	setup := func(limits Limits, claude http.HandlerFunc) (*Server, *atomic.Int64, func(string) (int, int)) {
		s, calls, used := spendingServer(t, limits, claude)
		svc := s.Extractor.(*extract.Service)
		noPage(s, svc.Model.(*extract.Claude), s.Usage.(*store.Store))
		return s, calls, used
	}
	ann := []string{"X-App-Transaction", "app-ann"}

	s, calls, used := setup(Limits{FreeMonthly: 5, Daily: 8}, reply("max_tokens", "{"))
	for range 12 {
		post(s, fmt.Sprintf(share, 1), ann...)
	}
	if month, day := used("ann"); calls.Load() != 5 || month != 5 || day != 5 {
		t.Errorf("cut off: %d calls, month %d, day %d", calls.Load(), month, day)
	}

	s, _, used = setup(Limits{FreeMonthly: 5, Daily: 3}, failWith(500))
	for i := range 5 {
		post(s, fmt.Sprintf(share, i), ann...)
	}
	if month, day := used("ann"); month != 0 || day != 3 {
		t.Errorf("our failure: month %d, day %d", month, day)
	}

	s, calls, used = setup(Limits{FreeMonthly: 5, Daily: 8}, reply("end_turn", `{"category":"idea","title":"Orzo"}`))
	for range 5 {
		if rec := post(s, fmt.Sprintf(share, 1), ann...); rec.Code != 200 {
			t.Fatalf("%d %s", rec.Code, rec.Body)
		}
	}
	if month, _ := used("ann"); calls.Load() != 1 || month != 1 {
		t.Errorf("same text again: %d calls, month %d", calls.Load(), month)
	}

	// Hanging up leaves the call running for whoever asks next, and it's counted.
	s, calls, used = setup(Limits{FreeMonthly: 5, Daily: 8}, func(w http.ResponseWriter, r *http.Request) {
		time.Sleep(200 * time.Millisecond)
		reply("end_turn", `{"category":"idea","title":"Orzo"}`)(w, r)
	})
	s.Timeout = 20 * time.Millisecond
	for i := range 8 {
		post(s, fmt.Sprintf(share, i), ann...)
	}
	time.Sleep(400 * time.Millisecond)
	if month, day := used("ann"); calls.Load() != 5 || month != 5 || day != 5 {
		t.Errorf("hanging up: %d calls, month %d, day %d", calls.Load(), month, day)
	}
}

// One person trying over and over while the model is down must not use up everyone's day.
func TestRepeatedFailuresStopCountingAsOurs(t *testing.T) {
	s, _, used := spendingServer(t, Limits{FreeMonthly: 5, Daily: 50}, failWith(500))
	for i := range 40 {
		post(s, fmt.Sprintf(`{"text":"%d: a long enough caption about lemon orzo with parmesan and basil"}`, i), "X-App-Transaction", "app-ann")
	}
	if month, day := used("ann"); month != 5 || day != maxFailures+5 {
		t.Errorf("month %d, day %d", month, day)
	}
}

func TestBusyIsNotCharged(t *testing.T) {
	s := &Server{Extractor: fakeExtractor{err: extract.ErrBusy}, Open: true, Logger: quiet}
	if rec := post(s, `{"text":"a"}`); rec.Code != http.StatusServiceUnavailable || rec.Header().Get("Retry-After") == "" {
		t.Errorf("got %d", rec.Code)
	}
}
