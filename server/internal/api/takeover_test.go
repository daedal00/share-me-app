package api

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net/http/httptest"
	"net/url"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/daedal00/share_me/server/internal/instagram"
	"github.com/daedal00/share_me/server/internal/store"
)

type inboxWorld struct {
	t      *testing.T
	server *Server
	db     *store.Store
}

func newInboxWorld(t *testing.T) *inboxWorld {
	t.Helper()
	db, err := store.Open(filepath.Join(t.TempDir(), "t.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = db.Close() })
	return &inboxWorld{t, &Server{Verifier: fakeVerifier{}, Logger: quiet, Limits: Limits{PerMinute: 1000}, Instagram: &Instagram{
		Username: "olmisaves", Inbox: db, Webhook: &instagram.Webhook{AppSecret: "secret", Inbox: db, Logger: quiet, Go: func(f func()) { f() }}}}, db}
}

func (w *inboxWorld) call(who, method, path, body string) (int, string) {
	r := httptest.NewRequest(method, path, strings.NewReader(body))
	r.Header.Set("X-App-Transaction", "app-"+who)
	rec := httptest.NewRecorder()
	w.server.Handler().ServeHTTP(rec, r)
	return rec.Code, rec.Body.String()
}

// deliver is Meta reporting something the owner of an Instagram account did.
func (w *inboxWorld) deliver(sender, event string) {
	w.t.Helper()
	body := fmt.Sprintf(`{"object":"instagram","entry":[{"messaging":[{"sender":{"id":%q},"timestamp":%d,%s}]}]}`, sender, time.Now().UnixMilli(), event)
	mac := hmac.New(sha256.New, []byte("secret"))
	_, _ = io.WriteString(mac, body)
	r := httptest.NewRequest("POST", "/v1/instagram/webhook", strings.NewReader(body))
	r.Header.Set("X-Hub-Signature-256", "sha256="+hex.EncodeToString(mac.Sum(nil)))
	rec := httptest.NewRecorder()
	w.server.Handler().ServeHTTP(rec, r)
	if rec.Code != 200 {
		w.t.Fatalf("webhook: %d", rec.Code)
	}
}

func (w *inboxWorld) sees(who string) string {
	_, body := w.call(who, "GET", "/v1/inbox", "")
	return body
}

const savedReel = `"message":{"mid":"r1","attachments":[{"type":"ig_reel","payload":{"title":"Private to Ann","url":"https://www.instagram.com/reel/ann/"}}]}`

// Mallory asks for a connection and gets Ann to tap whatever link comes back, or to send its code.
// Neither may give Mallory what Ann sends to ShareMe.
func TestATappedLinkCantTakeOverAnInstagramAccount(t *testing.T) {
	w := newInboxWorld(t)
	_, body := w.call("mallory", "POST", "/v1/inbox/connection", "")
	var link struct{ Code, URL string }
	_ = json.Unmarshal([]byte(body), &link)
	ref := link.Code
	if u, err := url.Parse(link.URL); err == nil && u.Query().Get("ref") != "" {
		ref = u.Query().Get("ref")
	}
	w.deliver("ann", `"referral":{"ref":"`+ref+`","source":"SHORTLINK"}`)
	w.deliver("ann", `"postback":{"referral":{"ref":"`+ref+`"}}`)
	w.deliver("ann", `"message":{"mid":"c1","text":"`+ref+`"}`)
	w.deliver("ann", savedReel)
	if got := w.sees("mallory"); strings.Contains(got, "Private to Ann") || strings.Contains(got, `"connected":true`) {
		t.Errorf("mallory sees %s", got)
	}
}

// The other way round: Mallory guesses codes, or learns one that's been used.
func TestCodesCantBeGuessedOrReused(t *testing.T) {
	w := newInboxWorld(t)
	code, _ := w.db.SenderCode("ann")
	for i := range codeTries {
		if status, _ := w.call("mallory", "POST", "/v1/inbox/connection", fmt.Sprintf(`{"code":"AAAA%04d"}`, 2222+i)); status != 422 {
			t.Fatalf("try %d: %d", i, status)
		}
	}
	if status, _ := w.call("mallory", "POST", "/v1/inbox/connection", `{"code":"`+code+`"}`); status != 429 {
		t.Errorf("one try too many: %d", status)
	}
	if status, body := w.call("ann", "POST", "/v1/inbox/connection", `{"code":"`+code+`"}`); status != 200 {
		t.Fatalf("ann: %d %s", status, body)
	}
	if status, _ := w.call("bob", "POST", "/v1/inbox/connection", `{"code":"`+code+`"}`); status != 422 {
		t.Errorf("used code: %d", status)
	}
	w.deliver("ann", savedReel)
	if !strings.Contains(w.sees("ann"), "Private to Ann") || strings.Contains(w.sees("bob"), "Private to Ann") {
		t.Error("the post went to the wrong place")
	}
}
