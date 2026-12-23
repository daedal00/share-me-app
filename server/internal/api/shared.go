package api

import (
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"strconv"
	"time"

	"github.com/daedal00/share_me/server/internal/shared"
	"github.com/daedal00/share_me/server/internal/store"
)

const (
	sharedPerMinute = 60 // requests for each member
	createsPerDay   = 5  // for each customer
	createsPerMonth = 20 // for each customer, so nobody fills the disk bit by bit
	joinsPerDay     = 20 // for each customer, and as many looks

	sharedBody = 64 << 10
	keysBody   = 160 << 10 // new keys for six people
)

// Shared collections. A member's own token lets them in. Starting and joining also need the usual proof, only to limit
// how often: who that is must never be stored or logged beside a collection or a member.
func (s *Server) sharedRoutes(mux *http.ServeMux) {
	if s.Shared == nil {
		return // the app reads 404 as "not offered here"
	}
	mux.HandleFunc("POST /v1/shared", s.newcomer(&s.creates, createsPerDay, func(w http.ResponseWriter, r *http.Request, by caller) error {
		var in struct{ ID, Member, Token string }
		if err := readBody(w, r, sharedBody, &in); err != nil {
			return err
		}
		// Only a number is stored, and not in the file with the collections.
		month := "s|" + s.now().UTC().Format("2006-01") + "|" + by.id
		isCounted := by.metered && s.Usage != nil
		if isCounted {
			if _, err := s.Usage.Reserve(month, createsPerMonth, s.now().AddDate(0, 2, 0)); errors.Is(err, store.ErrLimit) {
				return errTooManyStarted
			} else if err != nil {
				return err
			}
		}
		err := s.Shared.Create(shared.Who{Collection: in.ID, Token: in.Token}, in.Member)
		if err != nil && isCounted {
			_ = s.Usage.Refund(month)
		}
		return done(w, err)
	}))
	mux.HandleFunc("DELETE /v1/shared/{id}", s.owner(func(w http.ResponseWriter, _ *http.Request, who shared.Who) error {
		return done(w, s.Shared.End(who))
	}))
	mux.HandleFunc("POST /v1/shared/{id}/leave", s.member(func(w http.ResponseWriter, _ *http.Request, who shared.Who) error {
		return done(w, s.Shared.Leave(who))
	}))

	mux.HandleFunc("GET /v1/shared/{id}/changes", s.member(func(w http.ResponseWriter, r *http.Request, who shared.Who) error {
		after, err := strconv.ParseInt(r.FormValue("after"), 10, 64)
		if err != nil {
			return shared.ErrBad
		}
		at := shared.Position{After: after, Run: r.FormValue("run")}
		if text := r.FormValue("forgotten"); text != "" {
			if at.Forgotten, err = strconv.ParseInt(text, 10, 64); err != nil {
				return shared.ErrBad
			}
		}
		page, err := s.Shared.Changes(who, at)
		if err == nil && page.IsAhead && s.ahead.allow("", 1, time.Hour, s.now()) {
			s.logger().Error("a phone is ahead of the shared collections: was a snapshot restored without SHAREME_SHARED_RESTORED?")
		}
		return answer(w, page, err)
	}))
	mux.HandleFunc("POST /v1/shared/{id}/changes", s.member(func(w http.ResponseWriter, r *http.Request, who shared.Who) error {
		var in struct{ Changes []json.RawMessage }
		if err := readBody(w, r, sharedBody, &in); err != nil {
			return err
		}
		result, err := s.Shared.Write(who, in.Changes)
		return answer(w, result, err)
	}))
	mux.HandleFunc("POST /v1/shared/{id}/confirm", s.owner(func(w http.ResponseWriter, r *http.Request, who shared.Who) error {
		var in struct{ KeyNumber int64 }
		if err := readBody(w, r, sharedBody, &in); err != nil {
			return err
		}
		return done(w, s.Shared.Confirm(who, in.KeyNumber))
	}))
	mux.HandleFunc("POST /v1/shared/{id}/members/{member}/pause", s.owner(func(w http.ResponseWriter, r *http.Request, who shared.Who) error {
		return done(w, s.Shared.Pause(who, r.PathValue("member")))
	}))
	mux.HandleFunc("POST /v1/shared/{id}/members/{member}/remove", s.owner(func(w http.ResponseWriter, r *http.Request, who shared.Who) error {
		return done(w, s.Shared.Remove(who, r.PathValue("member")))
	}))
	// The usual way to remove someone. One request may have to remove several people, or none when someone has just left.
	mux.HandleFunc("POST /v1/shared/{id}/keys", s.owner(func(w http.ResponseWriter, r *http.Request, who shared.Who) error {
		var in shared.KeyChange
		if err := readBody(w, r, keysBody, &in); err != nil {
			return err
		}
		return done(w, s.Shared.ChangeKeys(who, in))
	}))

	mux.HandleFunc("POST /v1/shared/{id}/invites", s.owner(func(w http.ResponseWriter, r *http.Request, who shared.Who) error {
		var in shared.Invite
		if err := readBody(w, r, sharedBody, &in); err != nil {
			return err
		}
		expires, err := s.Shared.AddInvite(who, in)
		return answer(w, map[string]any{"expires": expires}, err)
	}))
	mux.HandleFunc("DELETE /v1/shared/{id}/invites/{invite}", s.owner(func(w http.ResponseWriter, r *http.Request, who shared.Who) error {
		return done(w, s.Shared.CancelInvite(who, r.PathValue("invite")))
	}))
	mux.HandleFunc("POST /v1/join/{invite}", s.newcomer(&s.looks, joinsPerDay, func(w http.ResponseWriter, r *http.Request, _ caller) error {
		var in struct{ JoinToken string }
		if err := readBody(w, r, sharedBody, &in); err != nil {
			return err
		}
		greeting, expires, err := s.Shared.Look(r.PathValue("invite"), in.JoinToken)
		return answer(w, map[string]any{"greeting": greeting, "expires": expires}, err)
	}))
	mux.HandleFunc("POST /v1/join/{invite}/accept", s.newcomer(&s.joins, joinsPerDay, func(w http.ResponseWriter, r *http.Request, _ caller) error {
		var in struct{ JoinToken, Member, Token string }
		if err := readBody(w, r, sharedBody, &in); err != nil {
			return err
		}
		welcome, err := s.Shared.Join(r.PathValue("invite"), in.JoinToken, in.Member, in.Token)
		return answer(w, map[string]any{"welcome": welcome}, err)
	}))
}

// newcomer checks who is asking, for people who have no member token yet.
func (s *Server) newcomer(limiter *rateLimiter, perDay int, handle func(http.ResponseWriter, *http.Request, caller) error) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		who, ok := s.admit(w, r)
		if !ok {
			return
		}
		if !limiter.allow(who.id, perDay, 24*time.Hour, s.now()) {
			w.Header().Set("Retry-After", "3600")
			writeError(w, http.StatusTooManyRequests, "slow_down", "too many requests today")
			return
		}
		s.sharedError(w, handle(w, r, who))
	}
}

type memberHandler func(http.ResponseWriter, *http.Request, shared.Who) error

func (s *Server) member(handle memberHandler) http.HandlerFunc { return s.insider(false, handle) }
func (s *Server) owner(handle memberHandler) http.HandlerFunc  { return s.insider(true, handle) }

// insider lets in only someone in the collection, or only its owner, before anything they sent is read.
func (s *Server) insider(ownerOnly bool, handle memberHandler) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		who := shared.Who{Collection: r.PathValue("id"), Token: bearer(r)}
		member, isOwner, err := s.Shared.Member(who)
		if err != nil {
			s.sharedError(w, err)
			return
		}
		if !s.members.allow(who.Collection+"/"+member, sharedPerMinute, time.Minute, s.now()) {
			w.Header().Set("Retry-After", "60")
			writeError(w, http.StatusTooManyRequests, "slow_down", "too many requests")
			return
		}
		if ownerOnly && !isOwner {
			s.sharedError(w, shared.ErrNotOwner)
			return
		}
		s.sharedError(w, handle(w, r, who))
	}
}

var (
	errTooBig         = errors.New("the request is too big")
	errTooManyStarted = errors.New("too many collections started this month")
)

func readBody(w http.ResponseWriter, r *http.Request, limit int64, out any) error {
	raw, err := io.ReadAll(http.MaxBytesReader(w, r.Body, limit))
	if tooBig := (*http.MaxBytesError)(nil); errors.As(err, &tooBig) {
		return errTooBig
	}
	if err != nil || json.Unmarshal(raw, out) != nil {
		return shared.ErrBad
	}
	return nil
}

func answer(w http.ResponseWriter, value any, err error) error {
	if err == nil {
		writeJSON(w, http.StatusOK, value)
	}
	return err
}

func done(w http.ResponseWriter, err error) error {
	if err == nil {
		w.WriteHeader(http.StatusNoContent)
	}
	return err
}

var sharedErrors = []struct {
	err    error
	status int
	code   string
}{
	{shared.ErrNotFound, http.StatusNotFound, "not_found"},
	{shared.ErrRemoved, http.StatusGone, "removed"},
	{shared.ErrLeft, http.StatusGone, "left"},
	{shared.ErrEnded, http.StatusGone, "ended"},
	{shared.ErrUsed, http.StatusGone, "used"},
	{shared.ErrNotOwner, http.StatusForbidden, "not_allowed"},
	{shared.ErrBad, http.StatusBadRequest, "bad_request"},
	{errTooBig, http.StatusRequestEntityTooLarge, "too_big"},
	{errTooManyStarted, http.StatusTooManyRequests, "too_many_started"},
	{shared.ErrOldKey, http.StatusConflict, "old_key"},
	{shared.ErrChanged, http.StatusConflict, "changed"},
	{shared.ErrWaiting, http.StatusConflict, "waiting"},
	{shared.ErrPaused, http.StatusConflict, "paused"},
	{shared.ErrTaken, http.StatusConflict, "taken"},
	{shared.ErrTooMany, http.StatusConflict, "too_many"},
	{shared.ErrFull, http.StatusConflict, "full"},
}

func (s *Server) sharedError(w http.ResponseWriter, err error) {
	if err == nil {
		return
	}
	for _, known := range sharedErrors {
		if errors.Is(err, known.err) {
			writeError(w, known.status, known.code, err.Error())
			return
		}
	}
	if errors.Is(err, shared.ErrNoRoom) {
		s.logger().Error("the shared collections file is full")
		w.Header().Set("Retry-After", "3600")
		writeError(w, http.StatusServiceUnavailable, "busy", "try again later")
		return
	}
	s.logger().Error("shared collections", "err", err)
	writeError(w, http.StatusInternalServerError, "failed", "try again")
}
