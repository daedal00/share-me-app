package api

import (
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"time"

	"github.com/daedal00/share_me/server/internal/instagram"
	"github.com/daedal00/share_me/server/internal/store"
)

// Inbox holds posts sent to ShareMe on Instagram. Implemented by store.Store.
type Inbox interface {
	Link(code, customer string) (sender string, err error)
	Keep(customer string) error
	Unlink(customer string) error
	Waiting(customer string) ([]store.InboxEntry, bool)
	Collected(customer string, ids []string) error
}

// codeTries is how many codes one customer can try in an hour. There are about 10^12.
const codeTries = 20

// Instagram turns on saving by direct message.
type Instagram struct {
	Username string
	Webhook  *instagram.Webhook
	Inbox    Inbox
}

func (s *Server) inboxRoutes(mux *http.ServeMux) {
	if s.Instagram == nil {
		return // the app reads 404 as "not offered here"
	}
	mux.HandleFunc("GET /v1/instagram/webhook", s.Instagram.Webhook.Verify)
	mux.HandleFunc("POST /v1/instagram/webhook", s.Instagram.Webhook.Receive)

	mux.HandleFunc("GET /v1/inbox", s.customer(func(w http.ResponseWriter, _ *http.Request, id string) error {
		entries, linked := s.Instagram.Inbox.Waiting(id)
		if err := s.Instagram.Inbox.Keep(id); err != nil {
			return err
		}
		if entries == nil {
			entries = []store.InboxEntry{}
		}
		writeJSON(w, http.StatusOK, map[string]any{"username": s.Instagram.Username, "connected": linked, "entries": entries})
		return nil
	}))
	mux.HandleFunc("POST /v1/inbox/collected", s.customer(func(w http.ResponseWriter, r *http.Request, id string) error {
		var in struct {
			IDs []string `json:"ids"`
		}
		if json.NewDecoder(http.MaxBytesReader(w, r.Body, 64<<10)).Decode(&in) != nil {
			writeError(w, http.StatusBadRequest, "bad_request", "invalid JSON body")
			return nil
		}
		if err := s.Instagram.Inbox.Collected(id, in.IDs); err != nil {
			return err
		}
		w.WriteHeader(http.StatusNoContent)
		return nil
	}))
	// The code comes from the chat with ShareMe on Instagram: see the instagram package for why.
	mux.HandleFunc("POST /v1/inbox/connection", s.customer(func(w http.ResponseWriter, r *http.Request, id string) error {
		var in struct {
			Code string `json:"code"`
		}
		if json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<10)).Decode(&in) != nil {
			writeError(w, http.StatusBadRequest, "bad_request", "invalid JSON body")
			return nil
		}
		if !s.codes.allow(id, codeTries, time.Hour, s.now()) {
			w.Header().Set("Retry-After", "3600")
			writeError(w, http.StatusTooManyRequests, "slow_down", "too many codes tried")
			return nil
		}
		code := strings.ToUpper(strings.NewReplacer(" ", "", "-", "", "\u00a0", "", "\n", "").Replace(in.Code))
		sender, err := s.Instagram.Inbox.Link(code, id)
		switch {
		case errors.Is(err, store.ErrBadCode):
			writeError(w, http.StatusUnprocessableEntity, "bad_code", "unknown or expired code")
			return nil
		case errors.Is(err, store.ErrAlreadyLinked):
			writeError(w, http.StatusConflict, "already_connected", err.Error())
			return nil
		case err != nil:
			return err
		}
		s.Instagram.Webhook.Connected(sender)
		writeJSON(w, http.StatusOK, map[string]any{"username": s.Instagram.Username, "connected": true})
		return nil
	}))
	mux.HandleFunc("DELETE /v1/inbox/connection", s.customer(func(w http.ResponseWriter, _ *http.Request, id string) error {
		if err := s.Instagram.Inbox.Unlink(id); err != nil {
			return err
		}
		w.WriteHeader(http.StatusNoContent)
		return nil
	}))
}

// customer wraps a handler with the same identity and rate checks as extraction.
func (s *Server) customer(handle func(http.ResponseWriter, *http.Request, string) error) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		who, ok := s.admit(w, r)
		if !ok {
			return
		}
		if err := handle(w, r, who.id); err != nil {
			s.logger().Error("inbox", "err", err)
			writeError(w, http.StatusInternalServerError, "failed", "try again")
		}
	}
}
