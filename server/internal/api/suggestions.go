package api

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"net/http"
	"net/url"
	"os"
	"slices"
	"time"

	"github.com/daedal00/share_me/server/internal/extract"
)

// Suggestion is a paid placement. The phone downloads every one and picks for itself, so the server
// never learns what anyone saved or was shown.
type Suggestion struct {
	ID         string     `json:"id"`
	Category   string     `json:"category"`
	Keywords   []string   `json:"keywords"` // at least one must appear in the item it's shown with
	Title      string     `json:"title"`
	Detail     string     `json:"detail,omitempty"`
	Advertiser string     `json:"advertiser"` // always shown, next to "Sponsored"
	URL        string     `json:"url"`
	Starts     *time.Time `json:"starts,omitempty"`
	Ends       *time.Time `json:"ends,omitempty"`
}

const maxSuggestions = 500

// Suggestions is a checked, ready-to-serve list.
type Suggestions struct {
	body []byte
	etag string
}

// LoadSuggestions reads a JSON array of suggestions. One mistake rejects the file: a paid placement
// that's quietly missing, or missing its advertiser, is worse than a server that says why it won't start.
func LoadSuggestions(path string) (*Suggestions, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	var list []Suggestion
	if err := json.Unmarshal(raw, &list); err != nil {
		return nil, err
	}
	if len(list) > maxSuggestions {
		return nil, fmt.Errorf("%d suggestions, more than %d", len(list), maxSuggestions)
	}
	seen := map[string]bool{}
	for i, s := range list {
		if err := s.check(); err != nil {
			return nil, fmt.Errorf("suggestion %d (%q): %w", i+1, s.ID, err)
		}
		if seen[s.ID] {
			return nil, fmt.Errorf("suggestion %d: id %q is used twice", i+1, s.ID)
		}
		seen[s.ID] = true
	}
	if list == nil {
		list = []Suggestion{}
	}
	body, err := json.Marshal(map[string]any{"suggestions": list})
	if err != nil {
		return nil, err
	}
	sum := sha256.Sum256(body)
	return &Suggestions{body: body, etag: `"` + hex.EncodeToString(sum[:8]) + `"`}, nil
}

func (s Suggestion) check() error {
	for _, field := range []struct {
		name, value string
		limit       int
	}{{"id", s.ID, 60}, {"title", s.Title, 80}, {"advertiser", s.Advertiser, 40}} {
		if field.value == "" || len([]rune(field.value)) > field.limit {
			return fmt.Errorf("%s must be 1 to %d characters", field.name, field.limit)
		}
	}
	if len([]rune(s.Detail)) > 140 {
		return fmt.Errorf("detail is over 140 characters")
	}
	if !extract.ValidCategory(s.Category) {
		return fmt.Errorf("unknown category %q", s.Category)
	}
	if len(s.Keywords) == 0 || len(s.Keywords) > 40 || slices.Contains(s.Keywords, "") {
		return fmt.Errorf("needs 1 to 40 keywords")
	}
	if u, err := url.Parse(s.URL); err != nil || u.Scheme != "https" || u.Hostname() == "" || u.User != nil {
		return fmt.Errorf("url must start with https://")
	}
	if s.Starts != nil && s.Ends != nil && !s.Ends.After(*s.Starts) {
		return fmt.Errorf("ends before it starts")
	}
	return nil
}

// ServeHTTP needs no identity: the list is the same for everyone, and asking who's calling would only
// give the server something to know about them.
func (s *Suggestions) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("ETag", s.etag)
	w.Header().Set("Cache-Control", "public, max-age=3600")
	if r.Header.Get("If-None-Match") == s.etag {
		w.WriteHeader(http.StatusNotModified)
		return
	}
	w.Header().Set("Content-Type", "application/json")
	_, _ = w.Write(s.body)
}
