package api

import (
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/daedal00/share_me/server/internal/shared"
)

func TestInviteLinks(t *testing.T) {
	t.Parallel()
	db, err := shared.Open(t.TempDir()+"/shared.db", "")
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	get := func(s *Server, path string) *httptest.ResponseRecorder {
		w := httptest.NewRecorder()
		s.Handler().ServeHTTP(w, httptest.NewRequest("GET", path, nil))
		return w
	}
	const file, page, app = "/.well-known/apple-app-site-association", "/j/abc", "ABCDE12345.com.example.shareme"
	for name, s := range map[string]*Server{"without an app": {Shared: db}, "without sharing": {AppID: app}} {
		if a, b := get(s, file).Code, get(s, page).Code; a != 404 || b != 404 {
			t.Errorf("%s: got %d and %d", name, a, b)
		}
	}
	s := &Server{Shared: db, AppID: app}
	w := get(s, file)
	if want := `{"applinks":{"details":[{"appIDs":["` + app + `"],"components":[{"/":"/j/*"}]}]}}`; w.Code != 200 || strings.TrimSpace(w.Body.String()) != want {
		t.Errorf("got %d %s", w.Code, w.Body)
	}
	if kind := w.Header().Get("Content-Type"); !strings.HasPrefix(kind, "application/json") {
		t.Errorf("got %s", kind)
	}
	w = get(s, page)
	if w.Code != 200 || !strings.Contains(w.Body.String(), "Join With an Invite") || strings.Contains(w.Body.String(), "<script") || strings.Contains(w.Body.String(), "abc") {
		t.Errorf("got %d %s", w.Code, w.Body)
	}
	for name, want := range map[string]string{"Referrer-Policy": "no-referrer", "Cache-Control": "no-store"} {
		if got := w.Header().Get(name); got != want {
			t.Errorf("%s: got %q", name, got)
		}
	}
	for id, want := range map[string]bool{app: true, "com.example.shareme": false, "ABCDE12345.": false, "ABCDE12345.shareme": false, app + "\"": false, "": false} {
		if ValidAppID(id) != want {
			t.Errorf("%q: want %v", id, want)
		}
	}
}
