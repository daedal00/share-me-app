// Package instagram receives posts people send to ShareMe's Instagram account, the way they'd send
// one to a friend, and queues them for the sender's phone.
package instagram

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"time"

	"github.com/daedal00/share_me/server/internal/store"
)

// Connecting an Instagram account
//
// The code goes from Instagram to the app: this chat gives it to the account, and the person types it in their
// own ShareMe. It used to go the other way, inside a link the app made. Anyone could make such a link, get
// someone to tap it, and from then on receive every post that person sent here. Now only someone who can read
// the account's messages can connect it, a tapped link can do no more than ask for a code in that same chat, and
// an account that's connected stays where it is until its owner sends "disconnect".

// Inbox is implemented by store.Store.
type Inbox interface {
	SenderCode(sender string) (string, error)
	Disconnect(sender string) error
	IsLinked(sender string) bool
	Enqueue(sender string, entry store.InboxEntry) (bool, error)
	Annotate(sender, id, note string, since time.Time) (bool, error)
	Unsend(sender string, ids []string) error
	Reserve(key string, limit int, expires time.Time) (int, error)
}

// Messenger talks back in the chat. Implemented by Client.
type Messenger interface {
	Send(ctx context.Context, to, text string) error
	React(ctx context.Context, to, messageID string) error
}

const (
	maxBody    = 1 << 20
	maxText    = 5_000 // an Instagram caption is at most 2,200
	maxNote    = 1_000
	maxPosts   = 10 // in one message
	noteWindow = 5 * time.Minute
)

// Replies are short: they arrive in the middle of someone's scrolling.
const (
	replyLinked  = "Connected. Send any reel or post here and it’ll be waiting in ShareMe. If this wasn’t you, send “disconnect”."
	replySaved   = "Got it, and it’s kept for 30 days. To see it in ShareMe, open the app, go to Settings, tap Connect Instagram and enter this code: "
	replyCode    = "Your ShareMe code is "
	replyCare    = "\n\nIt works for up to 15 minutes. Only enter it in your own ShareMe app, and never give it to anyone."
	replyAlready = "You’re already connected. To use a different ShareMe app, send “disconnect” first."
	replyGone    = "Disconnected. Anything still waiting was deleted. Send “connect” to start again."
	replyHelp    = "Send a reel, a post or a link and it’ll be saved to ShareMe."
	replyFull    = "Your ShareMe inbox is full. Open the app to collect what’s waiting, then send this again."
)

// Webhook handles Meta's calls. Every delivery must carry a signature made with the app secret.
type Webhook struct {
	VerifyToken string
	AppSecret   string
	Inbox       Inbox
	Messenger   Messenger
	Logger      *slog.Logger
	Now         func() time.Time

	// Go runs replies after Meta has its answer. Tests run them inline.
	Go func(func())
}

// Verify answers the check Meta makes when the webhook is set up.
func (h *Webhook) Verify(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	if h.VerifyToken == "" || q.Get("hub.mode") != "subscribe" ||
		subtle.ConstantTimeCompare([]byte(q.Get("hub.verify_token")), []byte(h.VerifyToken)) != 1 {
		http.Error(w, "forbidden", http.StatusForbidden)
		return
	}
	w.Header().Set("Content-Type", "text/plain")
	_, _ = io.WriteString(w, q.Get("hub.challenge"))
}

type delivery struct {
	Object string `json:"object"`
	Entry  []struct {
		Messaging []event `json:"messaging"`
	} `json:"entry"`
}

type referral struct {
	Ref string `json:"ref"`
}

type event struct {
	Sender struct {
		ID string `json:"id"`
	} `json:"sender"`
	Timestamp int64     `json:"timestamp"`
	Referral  *referral `json:"referral"`
	Postback  *struct {
		Referral *referral `json:"referral"`
	} `json:"postback"`
	Message *message `json:"message"`
}

type message struct {
	MID         string       `json:"mid"`
	Text        string       `json:"text"`
	IsEcho      bool         `json:"is_echo"`
	IsDeleted   bool         `json:"is_deleted"`
	Referral    *referral    `json:"referral"`
	Attachments []attachment `json:"attachments"`
}

type attachment struct {
	Type    string `json:"type"`
	Payload struct {
		URL    string `json:"url"`
		Title  string `json:"title"` // the post's caption
		ReelID reelID `json:"reel_video_id"`
	} `json:"payload"`
}

// reelID is Instagram's number for a reel. It says which reel this is when no link came with it, but it isn't the
// code in a reel's address, and Meta gives no way to get from one to the other, so no link is made from it.
type reelID string

var digits = regexp.MustCompile(`^[0-9]{1,32}$`)

// UnmarshalJSON takes it as text or as a number, and ignores anything else rather than refuse the delivery.
func (id *reelID) UnmarshalJSON(raw []byte) error {
	*id = ""
	if text := strings.Trim(string(raw), `"`); digits.MatchString(text) {
		*id = reelID(text)
	}
	return nil
}

// Receive stores what was sent before answering, so a crash means Meta tries again, not a lost post.
func (h *Webhook) Receive(w http.ResponseWriter, r *http.Request) {
	body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, maxBody))
	if err != nil {
		http.Error(w, "too large", http.StatusRequestEntityTooLarge)
		return
	}
	if !h.signed(body, r.Header.Get("X-Hub-Signature-256")) {
		http.Error(w, "forbidden", http.StatusForbidden)
		return
	}
	var d delivery
	if err := json.Unmarshal(body, &d); err != nil {
		http.Error(w, "bad request", http.StatusBadRequest)
		return
	}
	if d.Object == "instagram" {
		for _, entry := range d.Entry {
			for _, e := range entry.Messaging {
				if err := h.handle(e); err != nil {
					h.Logger.Error("instagram delivery", "err", err)
					http.Error(w, "try again", http.StatusInternalServerError)
					return
				}
			}
		}
	}
	w.WriteHeader(http.StatusOK)
}

func (h *Webhook) signed(body []byte, header string) bool {
	got, err := hex.DecodeString(strings.TrimPrefix(header, "sha256="))
	if err != nil || h.AppSecret == "" {
		return false
	}
	mac := hmac.New(sha256.New, []byte(h.AppSecret))
	mac.Write(body)
	return hmac.Equal(got, mac.Sum(nil))
}

func (h *Webhook) handle(e event) error {
	from, m := e.Sender.ID, e.Message
	if from == "" || (m != nil && m.IsEcho) {
		return nil
	}
	if m != nil && m.IsDeleted {
		if m.MID == "" {
			return nil
		}
		ids := make([]string, maxPosts+1)
		for i := range ids {
			ids[i] = entryID(m.MID, i)
		}
		return h.Inbox.Unsend(from, ids)
	}
	if m == nil || m.MID == "" || (m.Text == "" && len(m.Attachments) == 0) {
		// They opened the chat from a link. Whatever it says, all it gets them is their own code.
		if e.Referral != nil || (e.Postback != nil && e.Postback.Referral != nil) || (m != nil && m.Referral != nil) {
			return h.giveCode(from, replyCode)
		}
		return nil
	}

	saved := 0
	for i, a := range m.Attachments[:min(len(m.Attachments), maxPosts)] {
		entry, ok := h.entry(m.MID, i, e.Timestamp, a.Payload.URL, a.Payload.Title, a.Type, string(a.Payload.ReelID))
		if !ok {
			continue
		}
		if done, err := h.save(from, entry); done || err != nil {
			return err
		}
		saved++
	}
	text := strings.TrimSpace(m.Text)
	if text == "" {
		if saved > 0 {
			return h.confirm(from, m.MID)
		} else if len(m.Attachments) > 0 {
			h.once("help", from, replyHelp)
		}
		return nil
	}
	switch strings.ToLower(strings.Trim(text, " .!\"'“”‘’")) {
	case "connect":
		return h.giveCode(from, replyCode)
	case "disconnect":
		if err := h.Inbox.Disconnect(from); err != nil {
			return err
		}
		h.say(from, replyGone)
		return nil
	}
	if link := webLink.FindString(text); link != "" && saved == 0 {
		entry, ok := h.entry(m.MID, 0, e.Timestamp, link, strings.TrimSpace(strings.Replace(text, link, "", 1)), "link", "")
		if !ok { // an address of a picture or video file, and nothing else
			h.once("help", from, replyHelp)
			return nil
		}
		if done, err := h.save(from, entry); done || err != nil {
			return err
		}
		return h.confirm(from, m.MID)
	}
	// Instagram sends the words typed along with a post as their own message.
	noted, err := h.Inbox.Annotate(from, entryID(m.MID, maxPosts), clip(text, maxNote), h.now().Add(-noteWindow))
	if err != nil {
		return err
	}
	switch {
	case noted || saved > 0:
		return h.confirm(from, m.MID)
	case !h.Inbox.IsLinked(from):
		return h.giveCode(from, replyCode)
	}
	h.once("help", from, replyHelp)
	return nil
}

// save reports done when there's nothing more to say about this message.
func (h *Webhook) save(from string, entry store.InboxEntry) (done bool, err error) {
	added, err := h.Inbox.Enqueue(from, entry)
	if errors.Is(err, store.ErrQueueFull) {
		h.once("full", from, replyFull)
		return true, nil
	}
	return !added, err
}

var webLink = regexp.MustCompile(`https?://[^\s<>"]+`)

// entry turns a shared post into something to save. A photo or video that isn't a post has no
// caption to read, so it's refused rather than saved as an empty item. A reel with an id is kept even with nothing
// else: it's still in the person's chat, and the app says so.
func (h *Webhook) entry(mid string, index int, sent int64, link, caption, kind, reel string) (store.InboxEntry, bool) {
	switch kind {
	case "ig_reel", "reel", "ig_post", "post", "share", "link":
	default:
		return store.InboxEntry{}, false
	}
	caption = clip(strings.TrimSpace(caption), maxText)
	if !isPublicLink(link) {
		link = ""
	}
	if link == "" && caption == "" && reel == "" {
		return store.InboxEntry{}, false
	}
	at := time.UnixMilli(sent)
	if sent == 0 || at.After(h.now().Add(time.Minute)) {
		at = h.now()
	}
	return store.InboxEntry{ID: entryID(mid, index), CreatedAt: at.UTC(), URL: link, Text: caption, ReelID: reel}, true
}

// isPublicLink rejects the temporary media-file addresses Instagram sometimes gives in place of the
// post's own link. They stop working within days and lead to the file, not the post, so they're neither kept nor
// opened: the caption and the reel's id are saved without them.
func isPublicLink(raw string) bool {
	u, err := url.Parse(raw)
	if err != nil || (u.Scheme != "https" && u.Scheme != "http") || u.Hostname() == "" || len(raw) > 2000 {
		return false
	}
	host := strings.ToLower(u.Hostname())
	for _, media := range []string{"fbsbx.com", "cdninstagram.com", "fbcdn.net"} {
		if host == media || strings.HasSuffix(host, "."+media) {
			return false
		}
	}
	return true
}

// entryID is a stable UUID for a post in a message, or after the last of those for its words, so the phone and a repeated delivery agree on what is the same post.
func entryID(mid string, index int) string {
	sum := sha256.Sum256([]byte(mid + "|" + strconv.Itoa(index)))
	sum[6], sum[8] = sum[6]&0x0f|0x50, sum[8]&0x3f|0x80
	x := hex.EncodeToString(sum[:16])
	return strings.ToUpper(x[:8] + "-" + x[8:12] + "-" + x[12:16] + "-" + x[16:20] + "-" + x[20:])
}

func clip(s string, most int) string {
	if r := []rune(s); len(r) > most {
		return string(r[:most])
	}
	return s
}

// giveCode sends the account its own code. Nobody else can read it, so it proves whose account it is.
func (h *Webhook) giveCode(to, opening string) error {
	now := h.now().UTC()
	if _, err := h.Inbox.Reserve("igcode|"+to+"|"+now.Format("2006-01-02T15"), 10, now.Add(2*time.Hour)); err != nil {
		if errors.Is(err, store.ErrLimit) {
			return nil
		}
		return err
	}
	code, err := h.Inbox.SenderCode(to)
	switch {
	case errors.Is(err, store.ErrAlreadyLinked):
		h.say(to, replyAlready)
	case err != nil:
		return err
	default:
		h.say(to, opening+code[:4]+" "+code[4:]+replyCare)
	}
	return nil
}

// Connected tells the account it was connected, so its owner finds out if that wasn't them.
func (h *Webhook) Connected(sender string) { h.say(sender, replyLinked) }

// confirm answers with a heart, which doesn't add a message to scroll past. Until the sender is
// connected, words are needed, once a day.
func (h *Webhook) confirm(from, mid string) error {
	if !h.Inbox.IsLinked(from) {
		if h.first("connect", from) {
			return h.giveCode(from, replySaved)
		}
		return nil
	}
	h.run(func(ctx context.Context) error { return h.Messenger.React(ctx, from, mid) })
	return nil
}

// once sends a reply at most once a day per person.
func (h *Webhook) once(kind, to, text string) {
	if h.first(kind, to) {
		h.say(to, text)
	}
}

func (h *Webhook) first(kind, to string) bool {
	now := h.now().UTC()
	_, err := h.Inbox.Reserve("igsay|"+kind+"|"+to+"|"+now.Format("2006-01-02"), 1, now.AddDate(0, 0, 2))
	return err == nil
}

func (h *Webhook) say(to, text string) {
	h.run(func(ctx context.Context) error { return h.Messenger.Send(ctx, to, text) })
}

// run never fails the delivery: the post is already saved, and the reply is a courtesy.
func (h *Webhook) run(f func(context.Context) error) {
	if h.Messenger == nil {
		return
	}
	start := h.Go
	if start == nil {
		start = func(f func()) { go f() }
	}
	start(func() {
		ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
		defer cancel()
		if err := f(ctx); err != nil {
			h.Logger.Warn("instagram reply", "err", err)
		}
	})
}

func (h *Webhook) now() time.Time {
	if h.Now != nil {
		return h.Now()
	}
	return time.Now()
}
