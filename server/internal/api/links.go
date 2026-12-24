package api

import (
	"net/http"
	"regexp"
)

var appID = regexp.MustCompile(`^[A-Z0-9]{10}\.[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$`)

// ValidAppID reports whether id is a team ID, a dot and a bundle ID, like ABCDE12345.com.example.shareme.
func ValidAppID(id string) bool { return appID.MatchString(id) }

// For whoever opens an invite's link where the app isn't. The secret comes after the #, which browsers don't send.
const invitePage = `<!doctype html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width">
<meta name="robots" content="noindex">
<title>An invite to Olmi</title>
<style>body{font:18px/1.5 system-ui;max-width:32em;margin:15vh auto;padding:0 24px}@media(prefers-color-scheme:dark){body{background:#111;color:#eee}}</style>
<h1>You’re invited</h1>
<p>This link opens in Olmi on an iPhone.
<p>If you have the app, copy the whole message you were sent. Then open Olmi and choose <b>Join With an Invite</b>.
</html>
`

// Lets iPhones open invites in the app. Apple reads the first of these from the domain that the links are on.
func (s *Server) linkRoutes(mux *http.ServeMux) {
	if s.Shared == nil || s.AppID == "" {
		return
	}
	links := map[string]any{"applinks": map[string]any{"details": []any{
		map[string]any{"appIDs": []string{s.AppID}, "components": []any{map[string]string{"/": "/j/*"}}},
	}}}
	mux.HandleFunc("GET /.well-known/apple-app-site-association", func(w http.ResponseWriter, _ *http.Request) {
		writeJSON(w, http.StatusOK, links)
	})
	mux.HandleFunc("GET /j/{invite}", func(w http.ResponseWriter, _ *http.Request) {
		h := w.Header()
		h.Set("Content-Type", "text/html; charset=utf-8")
		h.Set("Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'")
		h.Set("Referrer-Policy", "no-referrer")
		h.Set("X-Content-Type-Options", "nosniff")
		h.Set("Cache-Control", "no-store")
		_, _ = w.Write([]byte(invitePage))
	})
}
