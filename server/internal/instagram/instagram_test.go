package instagram

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
	"time"

	"github.com/daedal00/share_me/server/internal/store"
)

type chat struct{ said []string }

func (c *chat) Send(_ context.Context, to, text string) error {
	c.said = append(c.said, to+": "+text)
	return nil
}
func (c *chat) React(_ context.Context, to, _ string) error {
	c.said = append(c.said, to+": <3")
	return nil
}

func setup(t *testing.T) (*Webhook, *store.Store, *chat) {
	t.Helper()
	db, err := store.Open(filepath.Join(t.TempDir(), "t.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = db.Close() })
	c := &chat{}
	return &Webhook{VerifyToken: "check", AppSecret: "secret", Inbox: db, Messenger: c,
		Logger: slog.New(slog.NewTextHandler(io.Discard, nil)), Go: func(f func()) { f() }}, db, c
}

func deliver(t *testing.T, h *Webhook, body string) int {
	t.Helper()
	mac := hmac.New(sha256.New, []byte("secret"))
	mac.Write([]byte(body))
	r := httptest.NewRequest("POST", "/", strings.NewReader(body))
	r.Header.Set("X-Hub-Signature-256", "sha256="+hex.EncodeToString(mac.Sum(nil)))
	w := httptest.NewRecorder()
	h.Receive(w, r)
	return w.Code
}

func link(t *testing.T, db *store.Store, sender, customer string) {
	t.Helper()
	code, err := db.SenderCode(sender)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := db.Link(code, customer); err != nil {
		t.Fatal(err)
	}
}

// codeIn finds the code in the last thing said to who.
func (c *chat) codeIn(t *testing.T, who string) string {
	t.Helper()
	if len(c.said) > 0 {
		if m := regexp.MustCompile("^" + who + `: .*\b([A-Z2-9]{4}) ([A-Z2-9]{4})\b`).FindStringSubmatch(strings.ReplaceAll(c.said[len(c.said)-1], "\n", " ")); m != nil {
			return m[1] + m[2]
		}
	}
	t.Fatalf("no code for %s in %v", who, c.said)
	return ""
}

func from(sender, mid, message string) string {
	return fmt.Sprintf(`{"object":"instagram","entry":[{"id":"1","messaging":[{"sender":{"id":%q},"recipient":{"id":"9"},"timestamp":%d,"message":{"mid":%q,%s}}]}]}`,
		sender, time.Now().UnixMilli(), mid, message)
}

const reel = `"attachments":[{"type":"ig_reel","payload":{"reel_video_id":"7","title":"Lemon orzo\n1 cup orzo","url":"https://www.instagram.com/reel/C4orzo/"}}]`

func TestVerifyAndSignature(t *testing.T) {
	h, db, _ := setup(t)
	for token, want := range map[string]int{"check": 200, "wrong": 403, "": 403} {
		w := httptest.NewRecorder()
		h.Verify(w, httptest.NewRequest("GET", "/?hub.mode=subscribe&hub.challenge=42&hub.verify_token="+token, nil))
		if w.Code != want || (want == 200 && w.Body.String() != "42") {
			t.Errorf("%q: %d %q", token, w.Code, w.Body)
		}
	}
	for _, sig := range []string{"", "sha256=", "sha256=00", "sha256=" + strings.Repeat("ab", 32)} {
		r := httptest.NewRequest("POST", "/", strings.NewReader(from("ann", "m1", reel)))
		r.Header.Set("X-Hub-Signature-256", sig)
		w := httptest.NewRecorder()
		h.Receive(w, r)
		if w.Code != 403 {
			t.Errorf("signature %q: %d", sig, w.Code)
		}
	}
	link(t, db, "ann", "c")
	if got, _ := db.Waiting("c"); len(got) != 0 {
		t.Error("forged post was saved")
	}
}

func TestSendConnectCollect(t *testing.T) {
	h, db, c := setup(t)
	deliver(t, h, from("ann", "m1", reel))
	if len(c.said) != 1 || !strings.Contains(c.said[0], "Connect Instagram") {
		t.Fatalf("unconnected reply = %v", c.said)
	}
	first := c.codeIn(t, "ann")
	deliver(t, h, from("ann", "m2", strings.ReplaceAll(reel, "C4orzo", "C5")))
	if len(c.said) != 1 {
		t.Errorf("nagged: %v", c.said)
	}
	deliver(t, h, from("ann", "m3", `"text":"Connect."`))
	if c.codeIn(t, "ann") != first {
		t.Error("a second code replaced the first")
	}
	if _, err := db.Link(first, "customer"); err != nil {
		t.Fatal(err)
	}
	h.Connected("ann")
	if c.said[len(c.said)-1] != "ann: "+replyLinked {
		t.Errorf("said %v", c.said)
	}
	deliver(t, h, from("ann", "m4", strings.ReplaceAll(reel, "C4orzo", "C6")))
	deliver(t, h, from("ann", "m4", strings.ReplaceAll(reel, "C4orzo", "C6"))) // repeated by Meta
	deliver(t, h, from("ann", "m5", `"text":"for friday"`))
	got, _ := db.Waiting("customer")
	if len(got) != 3 || got[0].URL != "https://www.instagram.com/reel/C4orzo/" || !strings.HasPrefix(got[0].Text, "Lemon orzo") || got[2].Note != "for friday" {
		t.Fatalf("waiting = %+v", got)
	}
	if last := c.said[len(c.said)-2:]; last[0] != "ann: <3" || last[1] != "ann: <3" {
		t.Errorf("said %v", c.said)
	}
}

// Whatever a tapped link says, it only gets the person who tapped it a code of their own.
func TestTappedLinkOnlyGivesACode(t *testing.T) {
	h, db, c := setup(t)
	theirs, _ := db.SenderCode("mallory")
	for _, ref := range []string{"connect", theirs, strings.Repeat("x", 5000)} {
		deliver(t, h, `{"object":"instagram","entry":[{"messaging":[{"sender":{"id":"ann"},"timestamp":1,"referral":{"ref":"`+ref+`","source":"SHORTLINK"}}]}]}`)
		if code := c.codeIn(t, "ann"); code == theirs || db.IsLinked("ann") || db.IsLinked("mallory") {
			t.Errorf("ref %.20q: code %s", ref, code)
		}
	}
}

func TestDisconnectFromTheChat(t *testing.T) {
	h, db, c := setup(t)
	link(t, db, "ann", "customer")
	deliver(t, h, from("ann", "m1", reel))
	deliver(t, h, from("ann", "m2", `"text":"connect"`))
	if !strings.HasSuffix(c.said[len(c.said)-1], replyAlready) {
		t.Errorf("said %v", c.said)
	}
	deliver(t, h, from("ann", "m3", `"text":"“Disconnect”"`))
	if got, linked := db.Waiting("customer"); linked || len(got) != 0 || db.IsLinked("ann") {
		t.Errorf("still connected: %v", got)
	}
}

func TestUnsendingTakesItBack(t *testing.T) {
	h, db, _ := setup(t)
	link(t, db, "ann", "c")
	deliver(t, h, from("ann", "m1", reel))
	deliver(t, h, from("ann", "m2", strings.ReplaceAll(reel, "C4orzo", "C5")))
	deliver(t, h, from("ann", "m3", `"text":"embarrassing"`))
	deliver(t, h, from("ann", "m1", `"is_deleted":true`))
	deliver(t, h, from("ann", "m3", `"is_deleted":true`))
	deliver(t, h, from("ann", "m1", reel)) // arrives again, late
	if got, _ := db.Waiting("c"); len(got) != 1 || !strings.HasSuffix(got[0].URL, "C5/") || got[0].Note != "" {
		t.Errorf("waiting = %+v", got)
	}
}

// A post and words in one message: the words are a note.
func TestWordsWithAPost(t *testing.T) {
	h, db, _ := setup(t)
	link(t, db, "ann", "c")
	deliver(t, h, from("ann", "m1", reel+`,"text":"for friday"`))
	if got, _ := db.Waiting("c"); len(got) != 1 || got[0].Note != "for friday" {
		t.Errorf("waiting = %+v", got)
	}
}

func TestWhatGetsSaved(t *testing.T) {
	for name, tc := range map[string]struct{ message, url, text, reel string }{
		"post":         {`"attachments":[{"type":"ig_post","payload":{"id":"1","title":"Café","url":"https://www.instagram.com/p/x/"}}]`, "https://www.instagram.com/p/x/", "Café", ""},
		"old post":     {`"attachments":[{"type":"share","payload":{"url":"https://www.instagram.com/p/x/"}}]`, "https://www.instagram.com/p/x/", "", ""},
		"media file":   {`"attachments":[{"type":"ig_reel","payload":{"title":"Tacos","url":"https://lookaside.fbsbx.com/ig_messaging_cdn/?asset_id=1&signature=x"}}]`, "", "Tacos", ""},
		"file, no cap": {`"attachments":[{"type":"ig_reel","payload":{"url":"https://scontent.cdninstagram.com/x.mp4"}}]`, "none", "", ""},
		"file and id":  {`"attachments":[{"type":"ig_reel","payload":{"reel_video_id":"17900000000000001","title":"Tacos","url":"https://lookaside.fbsbx.com/ig_messaging_cdn/?asset_id=1&signature=x"}}]`, "", "Tacos", "17900000000000001"},
		"only an id":   {`"attachments":[{"type":"ig_reel","payload":{"reel_video_id":17900000000000001,"url":"https://scontent.cdninstagram.com/x.mp4"}}]`, "", "", "17900000000000001"},
		"link and id":  {reel, "https://www.instagram.com/reel/C4orzo/", "Lemon orzo\n1 cup orzo", "7"},
		"odd id":       {`"attachments":[{"type":"ig_reel","payload":{"reel_video_id":{"a":[1]},"title":"Tacos"}}]`, "", "Tacos", ""},
		"address id":   {`"attachments":[{"type":"ig_reel","payload":{"reel_video_id":"https://x.fbsbx.com/1"}}]`, "none", "", ""},
		"video, id":    {`"attachments":[{"type":"video","payload":{"reel_video_id":"1","url":"https://x.fbsbx.com/1"}}]`, "none", "", ""},
		"pasted link":  {`"text":"try this https://example.com/pie tonight"`, "https://example.com/pie", "try this  tonight", ""},
		"photo":        {`"attachments":[{"type":"image","payload":{"url":"https://x.fbsbx.com/1"}}]`, "none", "", ""},
		"chatter":      {`"text":"saturday"`, "none", "", ""},
		"pasted file":  {`"text":"https://scontent.cdninstagram.com/x.mp4"`, "none", "", ""},
		"odd link":     {`"attachments":[{"type":"share","payload":{"url":"javascript:alert(1)"}}]`, "none", "", ""},
		"our own":      {`"is_echo":true,` + reel, "none", "", ""},
	} {
		h, db, _ := setup(t)
		link(t, db, "ann", "c")
		if status := deliver(t, h, from("ann", "m", tc.message)); status != 200 {
			t.Errorf("%s: status %d", name, status)
		}
		got, _ := db.Waiting("c")
		if tc.url == "none" {
			if len(got) != 0 {
				t.Errorf("%s: saved %+v", name, got)
			}
		} else if len(got) != 1 || got[0].URL != tc.url || got[0].Text != tc.text || got[0].ReelID != tc.reel {
			t.Errorf("%s: %+v", name, got)
		}
	}
}

func TestCodesAreNotSentForever(t *testing.T) {
	h, _, c := setup(t)
	for i := range 40 {
		deliver(t, h, from("eve", fmt.Sprint(i), `"text":"connect"`))
	}
	if len(c.said) != 10 {
		t.Errorf("sent %d messages", len(c.said))
	}
}

func TestClient(t *testing.T) {
	db, _ := store.Open(filepath.Join(t.TempDir(), "t.db"))
	defer db.Close()
	var bodies []map[string]any
	var auth string
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/refresh_access_token" {
			if r.URL.Query().Get("access_token") != "first" {
				t.Error("wrong token renewed")
			}
			_, _ = io.WriteString(w, `{"access_token":"second","token_type":"bearer","expires_in":5183944}`)
			return
		}
		auth = r.Header.Get("Authorization")
		var b map[string]any
		_ = json.NewDecoder(r.Body).Decode(&b)
		bodies = append(bodies, b)
		if len(bodies) == 3 {
			w.WriteHeader(400)
			_, _ = io.WriteString(w, `{"error":{"message":"outside window","code":10}}`)
		}
	}))
	defer ts.Close()
	ctx := context.Background()
	c := NewClient("first", db)
	c.Base = ts.URL
	if err := c.Send(ctx, "ann", "hi"); err != nil || auth != "Bearer first" {
		t.Fatal(err, auth)
	}
	if err := c.React(ctx, "ann", "m1"); err != nil || bodies[1]["sender_action"] != "react" {
		t.Fatal(err, bodies)
	}
	if err := c.Send(ctx, "ann", "hi"); err == nil || !strings.Contains(err.Error(), "outside window") {
		t.Errorf("err = %v", err)
	}
	if err := c.Renew(ctx, time.Now()); err != nil {
		t.Fatal(err)
	}
	again := NewClient("first", db) // after a restart
	if again.current().Value != "second" {
		t.Error("renewed token was lost")
	}
	if err := again.Renew(ctx, time.Now()); err != nil {
		t.Errorf("renewed too soon: %v", err)
	}
}
