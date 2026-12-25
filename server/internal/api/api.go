// Package api exposes the extraction service over HTTP.
package api

import (
	"context"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/daedal00/share_me/server/internal/extract"
	"github.com/daedal00/share_me/server/internal/shared"
	"github.com/daedal00/share_me/server/internal/store"
)

type Extractor interface {
	Extract(ctx context.Context, in extract.Input, budget extract.Budget) (*extract.ParsedItem, extract.Source, error)
}

// Verifier checks App Store proofs. Implemented by appstore.Verifier.
type Verifier interface {
	AppID(jws string) (string, error)
	IsPro(jws, appID string) (bool, error)
}

// Usage counts model calls. Implemented by store.Store.
type Usage interface {
	Reserve(key string, limit int, expires time.Time) (remaining int, err error)
	Refund(key string) error
	Used(key string) int
}

// Limits are counted in model calls. Cached and rule-based answers are always free.
type Limits struct {
	FreeMonthly int // per customer
	ProMonthly  int // per customer
	Daily       int // whole server: a ceiling on what one day can cost
	PerMinute   int // requests per caller, whatever answers them
	PerDay      int // links read per customer, which bounds what one can make us fetch and store
}

// Server wires routes. Callers prove themselves with Token (`Authorization: Bearer`, for people
// running their own server) or an App Store proof (Verifier). With neither, every call is refused
// unless Open is set.
type Server struct {
	Extractor Extractor
	Token     string
	Verifier  Verifier
	Open      bool
	Usage     Usage
	Limits    Limits
	Logger    *slog.Logger
	Timeout   time.Duration
	Now       func() time.Time
	Instagram *Instagram    // optional
	Shared    *shared.Store // optional
	AppID     string        // optional: the app that opens invites

	Suggestions *Suggestions    // optional
	Features    map[string]bool // overrides of what the app shows
	CanSave     func() error    // optional: what /healthz asks, at most once a minute

	health health

	rate  rateLimiter
	daily rateLimiter
	codes rateLimiter

	members, creates, looks, joins, ahead rateLimiter // for shared collections
}

type caller struct {
	id      string
	pro     bool
	metered bool
}

func (s *Server) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", s.healthz)
	mux.HandleFunc("POST /v1/extract", s.extract)
	s.inboxRoutes(mux)
	s.sharedRoutes(mux)
	s.linkRoutes(mux)
	mux.HandleFunc("GET /v1/config", s.config)
	if s.Suggestions != nil {
		mux.Handle("GET /v1/suggestions", s.Suggestions)
	}
	return s.middleware(mux)
}

// admit identifies the caller and applies the rate limit, answering the request itself if either fails.
func (s *Server) admit(w http.ResponseWriter, r *http.Request) (caller, bool) {
	who, ok := s.identify(r)
	if !ok {
		writeError(w, http.StatusUnauthorized, "unauthorized", "missing or invalid credentials")
		return who, false
	}
	if s.Limits.PerMinute > 0 && !s.rate.allow(who.id, s.Limits.PerMinute, time.Minute, s.now()) {
		w.Header().Set("Retry-After", "60")
		writeError(w, http.StatusTooManyRequests, "slow_down", "too many requests")
		return who, false
	}
	return who, true
}

func (s *Server) extract(w http.ResponseWriter, r *http.Request) {
	who, ok := s.admit(w, r)
	if !ok {
		return
	}
	if who.metered && s.Limits.PerDay > 0 && !s.daily.allow(who.id, s.Limits.PerDay, 24*time.Hour, s.now()) {
		w.Header().Set("Retry-After", "3600")
		writeError(w, http.StatusTooManyRequests, "slow_down", "too many requests today")
		return
	}
	var in extract.Input
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 128<<10))
	if err := dec.Decode(&in); err != nil {
		writeError(w, http.StatusBadRequest, "bad_request", "invalid JSON body")
		return
	}
	if in.Category != "" && !extract.ValidCategory(in.Category) {
		writeError(w, http.StatusBadRequest, "bad_request", "unknown category")
		return
	}

	timeout := s.Timeout
	if timeout == 0 {
		timeout = 60 * time.Second
	}
	ctx, cancel := context.WithTimeout(r.Context(), timeout)
	defer cancel()

	b := &budget{server: s, who: who}
	item, source, err := s.Extractor.Extract(ctx, in, b)
	if who.metered {
		w.Header().Set("X-ShareMe-Remaining", strconv.Itoa(b.remaining()))
	}
	switch {
	case err == nil:
		w.Header().Set("X-ShareMe-Source", string(source))
		writeJSON(w, http.StatusOK, item)
	case errors.Is(err, extract.ErrBudget):
		if b.serverFull {
			w.Header().Set("Retry-After", "3600")
			writeError(w, http.StatusServiceUnavailable, "busy", "try again later")
			return
		}
		writeError(w, http.StatusTooManyRequests, "allowance_used", "monthly allowance used up")
	case errors.Is(err, extract.ErrNoModel):
		// The app takes a code it doesn't know as "not available", and doesn't ask again by itself.
		writeError(w, http.StatusServiceUnavailable, "unavailable", err.Error())
	case errors.Is(err, extract.ErrBusy):
		w.Header().Set("Retry-After", "30")
		writeError(w, http.StatusServiceUnavailable, "busy", "try again later")
	case errors.Is(err, extract.ErrEmptyInput), errors.Is(err, extract.ErrBadLink):
		writeError(w, http.StatusBadRequest, "bad_request", err.Error())
	case errors.Is(err, extract.ErrNothingToRead):
		writeError(w, http.StatusUnprocessableEntity, "nothing_to_read", err.Error())
	case errors.Is(err, extract.ErrRefused):
		writeError(w, http.StatusUnprocessableEntity, "declined", err.Error())
	case errors.Is(err, context.DeadlineExceeded):
		writeError(w, http.StatusGatewayTimeout, "timeout", "extraction timed out")
	default:
		s.logger().Error("extract failed", "err", err)
		writeError(w, http.StatusBadGateway, "failed", "extraction failed")
	}
}

func bearer(r *http.Request) string {
	return strings.TrimPrefix(r.Header.Get("Authorization"), "Bearer ")
}

func (s *Server) identify(r *http.Request) (caller, bool) {
	if s.Token != "" {
		got := bearer(r)
		if subtle.ConstantTimeCompare([]byte(got), []byte(s.Token)) == 1 {
			return caller{id: "owner", pro: true}, true
		}
	}
	if s.Verifier != nil {
		if proof := r.Header.Get("X-App-Transaction"); proof != "" {
			appID, err := s.Verifier.AppID(proof)
			if err != nil {
				s.logger().Warn("rejected app transaction", "err", err)
				return caller{}, false
			}
			pro := false
			if tx := r.Header.Get("X-Pro-Transaction"); tx != "" {
				// A bad or lapsed Pro proof isn't fatal: the caller is still a real free customer.
				if pro, err = s.Verifier.IsPro(tx, appID); err != nil {
					s.logger().Warn("rejected pro transaction", "err", err)
				}
			}
			sum := sha256.Sum256([]byte(appID))
			return caller{id: hex.EncodeToString(sum[:16]), pro: pro, metered: true}, true
		}
	}
	if s.Open {
		return caller{id: "open"}, true
	}
	return caller{}, false
}

// maxFailures is how many failed calls that may have cost us one caller gets back a day.
const maxFailures = 5

// budget charges one model call to the caller's month and to the server's day.
type budget struct {
	server     *Server
	who        caller
	serverFull bool
}

func (b *budget) limit() int {
	if b.who.pro {
		return b.server.Limits.ProMonthly
	}
	return b.server.Limits.FreeMonthly
}

func (b *budget) monthKey() string {
	return "m|" + b.server.now().UTC().Format("2006-01") + "|" + b.who.id
}

func (b *budget) remaining() int {
	if b.server.Usage == nil {
		return 0
	}
	return max(b.limit()-b.server.Usage.Used(b.monthKey()), 0)
}

// Reserve charges before the call, so calls running at once can't pass a limit together. A refund depends on
// why the call failed:
//   - it surely cost nothing: both get it back;
//   - it may have cost us, but wasn't the caller's doing: they get it back, and the day keeps it, so the
//     ceiling on spending still holds. After maxFailures a day they don't, or one person trying over and
//     over while the model is down would use up everyone's day;
//   - anything else, such as an answer cut off for length, a refusal or hanging up: neither. Someone could
//     cause those on purpose, and would otherwise use up everyone's day for free.
func (b *budget) Reserve() (func(error), error) {
	u := b.server.Usage
	if u == nil {
		return func(error) {}, nil
	}
	now := b.server.now().UTC()
	month, day := "", ""
	refund := func(cause error) {
		notBilled := errors.Is(cause, extract.ErrNotBilled)
		forgiven := notBilled
		if month != "" && !notBilled && errors.Is(cause, extract.ErrOurFailure) {
			_, err := u.Reserve("f|"+now.Format("2006-01-02")+"|"+b.who.id, maxFailures, now.AddDate(0, 0, 2))
			forgiven = err == nil
		}
		if month != "" && forgiven {
			_ = u.Refund(month)
		}
		if day != "" && notBilled {
			_ = u.Refund(day)
		}
	}
	take := func(held *string, key string, limit int, expires time.Time) error {
		if _, err := u.Reserve(key, limit, expires); err != nil {
			refund(extract.ErrNotBilled) // the call won't be made
			if errors.Is(err, store.ErrLimit) {
				return extract.ErrBudget
			}
			return err
		}
		*held = key
		return nil
	}
	if b.who.metered {
		if err := take(&month, b.monthKey(), b.limit(), now.AddDate(0, 2, 0)); err != nil {
			return nil, err
		}
	}
	if b.server.Limits.Daily > 0 {
		if err := take(&day, "d|"+now.Format("2006-01-02"), b.server.Limits.Daily, now.AddDate(0, 0, 2)); err != nil {
			b.serverFull = errors.Is(err, extract.ErrBudget)
			return nil, err
		}
	}
	return refund, nil
}

// rateLimiter counts requests per caller in fixed windows of time.
type rateLimiter struct {
	mu     sync.Mutex
	window int64
	counts map[string]int
}

func (l *rateLimiter) allow(id string, limit int, per time.Duration, now time.Time) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	if w := now.UnixNano() / int64(per); w != l.window || l.counts == nil {
		l.window, l.counts = w, map[string]int{}
	}
	l.counts[id]++
	return l.counts[id] <= limit
}

func (s *Server) now() time.Time {
	if s.Now != nil {
		return s.Now()
	}
	return time.Now()
}

func (s *Server) logger() *slog.Logger {
	if s.Logger != nil {
		return s.Logger
	}
	return slog.Default()
}

type statusRecorder struct {
	http.ResponseWriter
	status int
}

func (r *statusRecorder) WriteHeader(code int) {
	r.status = code
	r.ResponseWriter.WriteHeader(code)
}

// route is what a request matched, for the log. What was asked for can name a shared collection or an invite, however
// it's spelled, so it is never logged.
func route(r *http.Request) string {
	if _, path, ok := strings.Cut(r.Pattern, " "); ok {
		return path
	}
	return "unknown"
}

// middleware logs each request (never links, captions, IDs or credentials), contains panics and sets
// headers that keep responses from being cached or sniffed.
func (s *Server) middleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		start := time.Now()
		rec := &statusRecorder{ResponseWriter: w, status: http.StatusOK}
		rec.Header().Set("X-Content-Type-Options", "nosniff")
		rec.Header().Set("Cache-Control", "no-store")
		defer func() {
			if p := recover(); p != nil {
				s.logger().Error("panic", "value", p)
				writeError(rec, http.StatusInternalServerError, "failed", "internal error")
			}
			s.logger().Info("request", "method", r.Method, "path", route(r), "status", rec.status,
				"source", rec.Header().Get("X-ShareMe-Source"), "duration", time.Since(start).Round(time.Millisecond))
		}()
		next.ServeHTTP(rec, r)
	})
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

func writeError(w http.ResponseWriter, status int, code, message string) {
	writeJSON(w, status, map[string]string{"code": code, "error": message})
}
