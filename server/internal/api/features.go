package api

import (
	"encoding/json"
	"fmt"
	"net/http"
	"slices"
	"strings"
)

// knownFeatures mirrors Feature in ShareMeKit. Checking names here turns a typo into an error at
// startup instead of a switch that quietly does nothing.
var knownFeatures = []string{"picks", "planning", "catchUp", "weeklyReminder", "dailyPick", "playPosts",
	"moreLikeThis", "collections", "editDetails", "groceries", "instagram", "instagramImport", "deepRead", "pro", "welcomeOffer", "suggestions",
	"interests", "sharedCollections"}

// ParseFeatures reads "catchUp=off,suggestions=on". Features left out keep the app's own default,
// which for weeklyReminder, dailyPick, instagram, instagramImport, pro, welcomeOffer, suggestions and sharedCollections
// is off in the App Store build.
func ParseFeatures(text string) (map[string]bool, error) {
	features := map[string]bool{}
	for _, pair := range strings.Split(text, ",") {
		if strings.TrimSpace(pair) == "" {
			continue
		}
		name, value, _ := strings.Cut(pair, "=")
		name, value = strings.TrimSpace(name), strings.TrimSpace(value)
		if !slices.Contains(knownFeatures, name) {
			return nil, fmt.Errorf("unknown feature %q; the names are %s", name, strings.Join(knownFeatures, ", "))
		}
		if value != "on" && value != "off" {
			return nil, fmt.Errorf("%s must be on or off", name)
		}
		features[name] = value == "on"
	}
	return features, nil
}

// config is the same for everyone, so it asks for no identity. It only shows and hides parts of the
// app; limits and access are always enforced here, whatever the app shows.
func (s *Server) config(w http.ResponseWriter, _ *http.Request) {
	features := s.Features
	if features == nil {
		features = map[string]bool{}
	}
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "public, max-age=300")
	_ = json.NewEncoder(w).Encode(map[string]any{"features": features})
}
