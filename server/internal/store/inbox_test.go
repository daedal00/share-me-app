package store

import (
	"errors"
	"fmt"
	"path/filepath"
	"strings"
	"testing"
	"time"

	bolt "go.etcd.io/bbolt"
)

func testStore(t *testing.T) (*Store, *time.Time) {
	t.Helper()
	s, err := Open(filepath.Join(t.TempDir(), "t.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = s.Close() })
	now := time.Date(2026, 12, 22, 9, 0, 0, 0, time.UTC)
	s.Now = func() time.Time { return now }
	return s, &now
}

func add(t *testing.T, s *Store, sender, id string) {
	t.Helper()
	if ok, err := s.Enqueue(sender, InboxEntry{ID: id, CreatedAt: s.Now(), Text: id}); !ok || err != nil {
		t.Fatalf("enqueue %s = %v, %v", id, ok, err)
	}
}

// connect is the honest path: the chat gives sender a code, and customer types it in.
func connect(t *testing.T, s *Store, sender, customer string) {
	t.Helper()
	code, err := s.SenderCode(sender)
	if err != nil {
		t.Fatal(err)
	}
	if got, err := s.Link(code, customer); got != sender || err != nil {
		t.Fatalf("link = %q, %v", got, err)
	}
}

func TestInboxLinkAndCollect(t *testing.T) {
	s, now := testStore(t)
	add(t, s, "ig1", "before") // sent before connecting
	first, _ := s.SenderCode("ig1")
	code, _ := s.SenderCode("ig1")
	if first != code {
		t.Error("asking twice made the first code useless")
	}
	if _, err := s.Link(code, "ann"); err != nil {
		t.Fatal(err)
	}
	if _, err := s.Link(code, "bob"); !errors.Is(err, ErrBadCode) {
		t.Errorf("used code: %v", err)
	}
	*now = now.Add(time.Second)
	add(t, s, "ig1", "after")
	got, linked := s.Waiting("ann")
	if !linked || len(got) != 2 || got[0].ID != "before" || got[1].ID != "after" {
		t.Fatalf("waiting = %+v, %v", got, linked)
	}

	// Someone else can neither see nor delete them.
	if got, linked := s.Waiting("bob"); linked || len(got) != 0 {
		t.Errorf("bob sees %+v", got)
	}
	_ = s.Collected("bob", []string{"before"})
	_ = s.Collected("ann", []string{"before"})
	if got, _ := s.Waiting("ann"); len(got) != 1 || got[0].ID != "after" {
		t.Errorf("after collecting = %+v", got)
	}
	// A repeated delivery of something already collected stays gone.
	if ok, _ := s.Enqueue("ig1", InboxEntry{ID: "before", CreatedAt: s.Now()}); ok {
		t.Error("repeat was accepted")
	}
}

func TestInboxExpiryAndUnlink(t *testing.T) {
	s, now := testStore(t)
	code, _ := s.SenderCode("ig1")
	*now = now.Add(codeLife + time.Second)
	if _, err := s.Link(code, "ann"); !errors.Is(err, ErrBadCode) {
		t.Errorf("expired code: %v", err)
	}
	connect(t, s, "ig1", "ann")
	add(t, s, "ig1", "a")
	_ = s.Unlink("ann")
	if got, linked := s.Waiting("ann"); linked || len(got) != 0 || s.IsLinked("ig1") {
		t.Error("still linked")
	}

	add(t, s, "ig1", "old")
	*now = now.Add(queueLife + time.Hour)
	_ = s.Sweep()
	connect(t, s, "ig1", "ann")
	if got, _ := s.Waiting("ann"); len(got) != 0 {
		t.Errorf("expired posts remain: %+v", got)
	}
}

// A connected account never moves by itself, whoever gets hold of a code.
func TestConnectedAccountsStayPut(t *testing.T) {
	s, _ := testStore(t)
	early, _ := s.SenderCode("ig1")
	connect(t, s, "ig2", "ann")
	connect(t, s, "ig1", "ann")
	if _, err := s.SenderCode("ig1"); !errors.Is(err, ErrAlreadyLinked) {
		t.Errorf("a code for a connected account: %v", err)
	}
	// As if two codes had been live at once.
	_ = s.db.Update(func(tx *bolt.Tx) error { return s.put(tx.Bucket(bucketInbox), "connect|"+early, "ig1", codeLife) })
	if _, err := s.Link(early, "mallory"); !errors.Is(err, ErrAlreadyLinked) {
		t.Errorf("moved: %v", err)
	}
	add(t, s, "ig1", "a")
	if got, linked := s.Waiting("mallory"); linked || len(got) != 0 {
		t.Errorf("mallory sees %v", got)
	}
	// Its owner can disconnect it from the chat, and then connect elsewhere.
	if err := s.Disconnect("ig1"); err != nil {
		t.Fatal(err)
	}
	if got, linked := s.Waiting("ann"); !linked || len(got) != 0 {
		t.Errorf("after disconnecting one of two: %v %v", got, linked)
	}
	connect(t, s, "ig1", "bob")
}

// Whoever keeps using the app stays connected. A phone that's gone stops being fed after a year.
func TestConnectionsLapse(t *testing.T) {
	s, now := testStore(t)
	connect(t, s, "ig1", "ann")
	connect(t, s, "ig2", "bob")
	*now = now.Add(200 * 24 * time.Hour)
	if err := s.Keep("ann"); err != nil {
		t.Fatal(err)
	}
	connect(t, s, "ig3", "bob") // renews the first one too
	*now = now.Add(200 * 24 * time.Hour)
	_ = s.Sweep()
	if !s.IsLinked("ig1") || !s.IsLinked("ig2") {
		t.Error("lapsed while in use")
	}
	*now = now.Add(200 * 24 * time.Hour)
	if _, linked := s.Waiting("ann"); linked || s.IsLinked("ig1") {
		t.Error("never lapses")
	}
	if s.Keep("ann") != nil || s.IsLinked("ig1") {
		t.Error("a lapsed connection came back")
	}
}

func TestUnsend(t *testing.T) {
	s, now := testStore(t)
	add(t, s, "ig1", "a")
	*now = now.Add(time.Second)
	add(t, s, "ig1", "b")
	for id, note := range map[string]string{"n1": "oops", "n2": "for friday"} {
		_, _ = s.Annotate("ig1", id, note, now.Add(-time.Minute))
	}
	_ = s.Unsend("ig2", []string{"b"}) // not theirs
	_ = s.Unsend("ig1", []string{"a", "n1", "late"})
	connect(t, s, "ig1", "ann")
	if got, _ := s.Waiting("ann"); len(got) != 1 || got[0].ID != "b" || got[0].Note != "for friday" {
		t.Errorf("waiting = %+v", got)
	}
	if ok, _ := s.Enqueue("ig1", InboxEntry{ID: "late", CreatedAt: s.Now()}); ok {
		t.Error("kept a post that was already unsent")
	}
}

func TestStrangersCantFillTheInbox(t *testing.T) {
	s, _ := testStore(t)
	for i := range maxStranger {
		add(t, s, "ig1", fmt.Sprint(i))
	}
	if _, err := s.Enqueue("ig1", InboxEntry{ID: "more", CreatedAt: s.Now()}); !errors.Is(err, ErrQueueFull) {
		t.Errorf("err = %v", err)
	}
	connect(t, s, "ig1", "ann")
	add(t, s, "ig1", "more")
}

func TestAnnotateOnlyRecent(t *testing.T) {
	s, now := testStore(t)
	add(t, s, "ig1", "a")
	if ok, _ := s.Annotate("ig1", "n1", "for friday", now.Add(-time.Minute)); !ok {
		t.Error("recent post not annotated")
	}
	if ok, _ := s.Annotate("ig1", "n2", "late", now.Add(time.Minute)); ok {
		t.Error("old post annotated")
	}
	connect(t, s, "ig1", "ann")
	if got, _ := s.Waiting("ann"); got[0].Note != "for friday" {
		t.Errorf("note = %q", got[0].Note)
	}
}

func TestCodesAlwaysHaveADigit(t *testing.T) {
	for range 2000 { // about 1 in 10 random codes would have none
		code, err := randomCode()
		if err != nil || len(code) != CodeLength || !strings.ContainsAny(code, "23456789") {
			t.Fatalf("code %q, %v", code, err)
		}
	}
}

// "disconnect" is what the chat tells people to do, so it has to cancel a code someone else has seen.
func TestDisconnectCancelsAnUnusedCode(t *testing.T) {
	s, now := testStore(t)
	leaked, _ := s.SenderCode("ig1")
	if err := s.Disconnect("ig1"); err != nil {
		t.Fatal(err)
	}
	if _, err := s.Link(leaked, "mallory"); !errors.Is(err, ErrBadCode) {
		t.Errorf("cancelled code: %v", err)
	}
	fresh, _ := s.SenderCode("ig1")
	if fresh == leaked {
		t.Error("the cancelled code came back")
	}
	*now = now.Add(codeLife - time.Minute)
	if again, _ := s.SenderCode("ig1"); again != fresh {
		t.Error("asking again changed the code")
	}
	*now = now.Add(2 * time.Minute)
	if _, err := s.Link(fresh, "ann"); !errors.Is(err, ErrBadCode) {
		t.Errorf("asking again made the code last longer: %v", err)
	}
}
