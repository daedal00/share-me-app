package api

import (
	"net/http/httptest"
	"os"
	"regexp"
	"slices"
	"strings"
	"testing"
)

func TestFeatures(t *testing.T) {
	features, err := ParseFeatures(" catchUp=off, suggestions = on,")
	if err != nil || len(features) != 2 || features["catchUp"] || !features["suggestions"] {
		t.Fatalf("%v, %v", features, err)
	}
	for _, bad := range []string{"catchup=off", "catchUp", "catchUp=maybe"} {
		if _, err := ParseFeatures(bad); err == nil {
			t.Errorf("%q was accepted", bad)
		}
	}
	for want, s := range map[string]*Server{
		`{"features":{"catchUp":false,"suggestions":true}}`: {Token: "secret", Features: features},
		`{"features":{}}`: {Token: "secret"},
	} {
		w := httptest.NewRecorder()
		s.Handler().ServeHTTP(w, httptest.NewRequest("GET", "/v1/config", nil))
		if w.Code != 200 || strings.TrimSpace(w.Body.String()) != want {
			t.Errorf("%d %s, want %s", w.Code, w.Body, want)
		}
	}
}

// The app and the server must agree on the names.
func TestFeatureNamesMatchTheApp(t *testing.T) {
	source, err := os.ReadFile("../../../ShareMeKit/Sources/ShareMeKit/FeatureFlags.swift")
	if err != nil {
		t.Skip("app source not here")
	}
	var names []string
	for _, m := range regexp.MustCompile(`(?m)^    case (\w+)$`).FindAllStringSubmatch(string(source), -1) {
		names = append(names, m[1])
	}
	if !slices.Equal(names, knownFeatures) {
		t.Errorf("app has %v, server has %v", names, knownFeatures)
	}
}
