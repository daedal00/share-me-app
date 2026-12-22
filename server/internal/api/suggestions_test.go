package api

import (
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

const goodSuggestion = `{"id":"pan","category":"recipe","keywords":["orzo"],"title":"A wide pan","advertiser":"Panmakers","url":"https://example.com/pan"}`

func load(t *testing.T, body string) (*Suggestions, error) {
	t.Helper()
	path := filepath.Join(t.TempDir(), "s.json")
	if err := os.WriteFile(path, []byte(body), 0o600); err != nil {
		t.Fatal(err)
	}
	return LoadSuggestions(path)
}

func TestSuggestionsAreServedWithoutIdentity(t *testing.T) {
	list, err := load(t, "["+goodSuggestion+"]")
	if err != nil {
		t.Fatal(err)
	}
	s := &Server{Token: "secret", Suggestions: list}
	r := httptest.NewRequest("GET", "/v1/suggestions", nil)
	w := httptest.NewRecorder()
	s.Handler().ServeHTTP(w, r)
	if w.Code != 200 || !strings.Contains(w.Body.String(), `"advertiser":"Panmakers"`) {
		t.Fatalf("%d %s", w.Code, w.Body)
	}
	r.Header.Set("If-None-Match", w.Header().Get("ETag"))
	w = httptest.NewRecorder()
	s.Handler().ServeHTTP(w, r)
	if w.Code != 304 || w.Body.Len() != 0 {
		t.Errorf("unchanged list = %d", w.Code)
	}

	w = httptest.NewRecorder()
	(&Server{Token: "secret"}).Handler().ServeHTTP(w, httptest.NewRequest("GET", "/v1/suggestions", nil))
	if w.Code != 404 {
		t.Errorf("not configured = %d", w.Code)
	}
}

func TestSuggestionMistakesAreRefused(t *testing.T) {
	for name, body := range map[string]string{
		"not json":      "nope",
		"no advertiser": "[" + strings.Replace(goodSuggestion, "Panmakers", "", 1) + "]",
		"plain http":    "[" + strings.Replace(goodSuggestion, "https:", "http:", 1) + "]",
		"script link":   "[" + strings.Replace(goodSuggestion, "https://example.com/pan", "javascript:alert(1)", 1) + "]",
		"category":      "[" + strings.Replace(goodSuggestion, `"recipe"`, `"pets"`, 1) + "]",
		"no keywords":   "[" + strings.Replace(goodSuggestion, `"orzo"`, "", 1) + "]",
		"repeated":      "[" + goodSuggestion + "," + goodSuggestion + "]",
		"dates":         "[" + strings.Replace(goodSuggestion, "{", `{"starts":"2027-01-02T00:00:00Z","ends":"2027-01-01T00:00:00Z",`, 1) + "]",
	} {
		if _, err := load(t, body); err == nil {
			t.Errorf("%s was accepted", name)
		}
	}
	if _, err := load(t, "[]"); err != nil {
		t.Errorf("empty list: %v", err)
	}
}
