package api

import (
	"encoding/json"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/daedal00/share_me/server/internal/instagram"
	"github.com/daedal00/share_me/server/internal/store"
)

func TestInboxOverHTTP(t *testing.T) {
	db, err := store.Open(filepath.Join(t.TempDir(), "t.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	s := &Server{Verifier: fakeVerifier{}, Limits: Limits{PerMinute: 100},
		Instagram: &Instagram{Username: "olmisaves", Inbox: db, Webhook: &instagram.Webhook{Inbox: db}}}
	call := func(method, path, body, proof string) (int, map[string]any) {
		r := httptest.NewRequest(method, path, strings.NewReader(body))
		if proof != "" {
			r.Header.Set("X-App-Transaction", proof)
		}
		w := httptest.NewRecorder()
		s.Handler().ServeHTTP(w, r)
		var out map[string]any
		_ = json.Unmarshal(w.Body.Bytes(), &out)
		return w.Code, out
	}

	for _, path := range []string{"GET /v1/inbox", "POST /v1/inbox/connection", "DELETE /v1/inbox/connection", "POST /v1/inbox/collected"} {
		method, path, _ := strings.Cut(path, " ")
		if code, _ := call(method, path, "{}", ""); code != 401 {
			t.Errorf("%s %s without proof = %d", method, path, code)
		}
	}
	if status, out := call("POST", "/v1/inbox/connection", `{"code":"ABCD2345"}`, "app-1"); status != 422 || out["code"] != "bad_code" {
		t.Errorf("wrong code = %d %v", status, out)
	}
	code, err := db.SenderCode("ig")
	if err != nil {
		t.Fatal(err)
	}
	// Typed the way the chat shows it, in lowercase.
	status, link := call("POST", "/v1/inbox/connection", `{"code":" `+strings.ToLower(code[:4]+" "+code[4:])+`"}`, "app-1")
	if status != 200 || link["username"] != "olmisaves" {
		t.Fatalf("connection = %d %v", status, link)
	}
	_, _ = db.Enqueue("ig", store.InboxEntry{ID: "A", CreatedAt: time.Now(), URL: "https://www.instagram.com/reel/x/", ReelID: "17900000000000001"})
	_, inbox := call("GET", "/v1/inbox", "", "app-1")
	if inbox["connected"] != true || len(inbox["entries"].([]any)) != 1 {
		t.Fatalf("inbox = %v", inbox)
	}
	if entry := inbox["entries"].([]any)[0].(map[string]any); entry["reelId"] != "17900000000000001" {
		t.Errorf("entry = %v", entry)
	}
	if status, _ := call("POST", "/v1/inbox/collected", `{"ids":["A"]}`, "app-1"); status != 204 {
		t.Errorf("collected = %d", status)
	}
	if status, _ := call("DELETE", "/v1/inbox/connection", "", "app-1"); status != 204 {
		t.Errorf("disconnect = %d", status)
	}
	_, inbox = call("GET", "/v1/inbox", "", "app-1")
	if inbox["connected"] != false || len(inbox["entries"].([]any)) != 0 {
		t.Errorf("after = %v", inbox)
	}

	s.Instagram = nil
	if status, _ := call("GET", "/v1/inbox", "", "app-1"); status != 404 {
		t.Errorf("not configured = %d", status)
	}
}
