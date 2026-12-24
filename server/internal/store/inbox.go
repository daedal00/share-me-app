package store

import (
	"crypto/rand"
	"encoding/json"
	"errors"
	"slices"
	"strings"
	"time"

	bolt "go.etcd.io/bbolt"
)

// The inbox holds posts people sent to ShareMe's Instagram account until their phone collects them.
// Posts are queued under the Instagram sender, so ones sent before connecting aren't lost.

var bucketInbox = []byte("inbox")

const (
	codeLife    = 15 * time.Minute
	queueLife   = 30 * 24 * time.Hour
	seenLife    = 7 * 24 * time.Hour
	linkLife    = 365 * 24 * time.Hour // since the app last asked for posts
	maxQueue    = 500
	maxStranger = 100 // before connecting, when anyone on Instagram can send
	maxNotes    = 20
	codeLetters = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789" // 32, without the look-alikes I, O, 0 and 1
	// CodeLength characters make about 10^12 codes, each good for one use within codeLife.
	CodeLength = 8
)

// InboxEntry is one saved post waiting for its owner.
type InboxEntry struct {
	ID        string    `json:"id"`
	CreatedAt time.Time `json:"createdAt"`
	URL       string    `json:"url,omitempty"`
	Text      string    `json:"text,omitempty"`
	ReelID    string    `json:"reelId,omitempty"`
	Note      string    `json:"note,omitempty"`
}

// queued is an entry with the messages its notes came in, so one that's unsent can be taken out again.
type queued struct {
	InboxEntry
	Notes []sentNote `json:"notes,omitempty"`
}

type sentNote struct{ ID, Text string }

var (
	ErrBadCode       = errors.New("unknown or expired code")
	ErrAlreadyLinked = errors.New("this Instagram account is already connected")
	ErrQueueFull     = errors.New("too many posts waiting")
)

func (s *Store) put(b *bolt.Bucket, key string, value any, life time.Duration) error {
	v, err := json.Marshal(value)
	if err != nil {
		return err
	}
	raw, err := json.Marshal(envelope{Expires: s.Now().Add(life), Value: v})
	if err != nil {
		return err
	}
	return b.Put([]byte(key), raw)
}

func (s *Store) get(b *bolt.Bucket, key string, out any) bool {
	var e envelope
	raw := b.Get([]byte(key))
	return raw != nil && json.Unmarshal(raw, &e) == nil && !s.Now().After(e.Expires) && json.Unmarshal(e.Value, out) == nil
}

// randomCode always includes a digit, so a code typed in lowercase can't be mistaken for a word.
func randomCode() (string, error) {
	raw := make([]byte, CodeLength)
	for {
		if _, err := rand.Read(raw); err != nil {
			return "", err
		}
		for i := range raw {
			raw[i] = codeLetters[int(raw[i])%len(codeLetters)] // 256 is a multiple of 32, so this isn't biased
		}
		if code := string(raw); strings.ContainsAny(code, "23456789") {
			return code, nil
		}
	}
}

// SenderCode returns the one-time code that connects sender, for that account's own chat and nobody else.
// Asking again within its life gives the same one, so it doesn't matter which message the person reads. That
// doesn't make it last longer, or a code someone else has seen could be kept alive.
func (s *Store) SenderCode(sender string) (code string, err error) {
	fresh, err := randomCode()
	if err != nil {
		return "", err
	}
	err = s.db.Update(func(tx *bolt.Tx) error {
		b := tx.Bucket(bucketInbox)
		var customer string
		if s.get(b, "sender|"+sender, &customer) {
			return ErrAlreadyLinked
		}
		if s.get(b, "asked|"+sender, &code) {
			return nil
		}
		code = fresh
		if err := s.put(b, "asked|"+sender, code, codeLife); err != nil {
			return err
		}
		return s.put(b, "connect|"+code, sender, codeLife)
	})
	return code, err
}

// Link uses up a code and connects the Instagram account it was sent to with customer. An account that's
// connected elsewhere stays there until its owner disconnects it.
func (s *Store) Link(code, customer string) (sender string, err error) {
	err = s.db.Update(func(tx *bolt.Tx) error {
		b := tx.Bucket(bucketInbox)
		if !s.get(b, "connect|"+code, &sender) {
			return ErrBadCode
		}
		var owner string
		if s.get(b, "sender|"+sender, &owner) && owner != customer {
			return ErrAlreadyLinked
		}
		for _, used := range []string{"connect|" + code, "asked|" + sender} {
			if err := b.Delete([]byte(used)); err != nil {
				return err
			}
		}
		return s.setSenders(b, customer, func(all []string) []string {
			if slices.Contains(all, sender) {
				return all
			}
			return append(all, sender)
		})
	})
	return sender, err
}

// Disconnect forgets one Instagram account and everything still waiting from it.
func (s *Store) Disconnect(sender string) error {
	return s.db.Update(func(tx *bolt.Tx) error {
		b := tx.Bucket(bucketInbox)
		var customer string
		if s.get(b, "sender|"+sender, &customer) {
			if err := s.setSenders(b, customer, func(all []string) []string {
				return slices.DeleteFunc(all, func(x string) bool { return x == sender })
			}); err != nil {
				return err
			}
		}
		return s.forget(b, sender)
	})
}

// forget also cancels a code that hasn't been used, in case someone else has it.
func (s *Store) forget(b *bolt.Bucket, sender string) error {
	gone := append(keys(b, queuePrefix(sender)), []byte("sender|"+sender), []byte("asked|"+sender))
	var code string
	if s.get(b, "asked|"+sender, &code) {
		gone = append(gone, []byte("connect|"+code))
	}
	for _, k := range gone {
		if err := b.Delete(k); err != nil {
			return err
		}
	}
	return nil
}

func (s *Store) setSenders(b *bolt.Bucket, customer string, change func([]string) []string) error {
	var all []string
	s.get(b, "customer|"+customer, &all)
	return s.saveSenders(b, customer, change(all))
}

func (s *Store) saveSenders(b *bolt.Bucket, customer string, all []string) error {
	for _, sender := range all {
		if err := s.put(b, "sender|"+sender, customer, linkLife); err != nil {
			return err
		}
	}
	return s.put(b, "customer|"+customer, all, linkLife)
}

// Unlink forgets a customer's Instagram accounts and everything still waiting from them.
func (s *Store) Unlink(customer string) error {
	return s.db.Update(func(tx *bolt.Tx) error {
		b := tx.Bucket(bucketInbox)
		var senders []string
		s.get(b, "customer|"+customer, &senders)
		for _, sender := range senders {
			if err := s.forget(b, sender); err != nil {
				return err
			}
		}
		return b.Delete([]byte("customer|" + customer))
	})
}

// IsLinked reports whether an Instagram sender is connected to anyone.
func (s *Store) IsLinked(sender string) (linked bool) {
	_ = s.db.View(func(tx *bolt.Tx) error {
		var customer string
		linked = s.get(tx.Bucket(bucketInbox), "sender|"+sender, &customer)
		return nil
	})
	return linked
}

func queuePrefix(sender string) string { return "queue|" + sender + "|" }

func keys(b *bolt.Bucket, prefix string) (found [][]byte) {
	c := b.Cursor()
	for k, _ := c.Seek([]byte(prefix)); k != nil && strings.HasPrefix(string(k), prefix); k, _ = c.Next() {
		found = append(found, slices.Clone(k))
	}
	return found
}

// Enqueue keeps a post for its sender. It returns false for one already received: Instagram
// repeats deliveries, sometimes after the phone has collected the first.
func (s *Store) Enqueue(sender string, entry InboxEntry) (added bool, err error) {
	err = s.db.Update(func(tx *bolt.Tx) error {
		b := tx.Bucket(bucketInbox)
		var seen bool
		if s.get(b, "seen|"+entry.ID, &seen) {
			return nil
		}
		limit, customer := maxStranger, ""
		if s.get(b, "sender|"+sender, &customer) {
			limit = maxQueue
		}
		if len(keys(b, queuePrefix(sender))) >= limit {
			return ErrQueueFull
		}
		if err := s.put(b, "seen|"+entry.ID, true, seenLife); err != nil {
			return err
		}
		added = true
		// The time in the key keeps a queue in the order things were sent.
		key := queuePrefix(sender) + entry.CreatedAt.UTC().Format("20060102T150405.000") + "|" + entry.ID
		return s.put(b, key, entry, queueLife)
	})
	return added && err == nil, err
}

// Annotate adds a note, sent as message id, to the sender's newest waiting post if it arrived after since.
func (s *Store) Annotate(sender, id, note string, since time.Time) (done bool, err error) {
	err = s.db.Update(func(tx *bolt.Tx) error {
		b := tx.Bucket(bucketInbox)
		var seen bool
		if s.get(b, "seen|"+id, &seen) {
			done = true // repeated by Instagram
			return nil
		}
		waiting := keys(b, queuePrefix(sender))
		if len(waiting) == 0 {
			return nil
		}
		last := string(waiting[len(waiting)-1])
		var entry queued
		if !s.get(b, last, &entry) || entry.CreatedAt.Before(since) || len(entry.Notes) >= maxNotes {
			return nil
		}
		entry.Notes = append(entry.Notes, sentNote{id, note})
		done = true
		if err := s.put(b, "seen|"+id, true, seenLife); err != nil {
			return err
		}
		return s.put(b, last, entry, queueLife)
	})
	return done, err
}

// Unsend takes back what was sent in a message: the posts and notes with these ids. One that arrives after it
// was unsent isn't kept either.
func (s *Store) Unsend(sender string, ids []string) error {
	return s.db.Update(func(tx *bolt.Tx) error {
		b := tx.Bucket(bucketInbox)
		for _, id := range ids {
			if err := s.put(b, "seen|"+id, true, seenLife); err != nil {
				return err
			}
		}
		for _, k := range keys(b, queuePrefix(sender)) {
			key := string(k)
			if slices.Contains(ids, key[strings.LastIndex(key, "|")+1:]) {
				if err := b.Delete(k); err != nil {
					return err
				}
				continue
			}
			var entry queued
			if !s.get(b, key, &entry) {
				continue
			}
			before := len(entry.Notes)
			entry.Notes = slices.DeleteFunc(entry.Notes, func(n sentNote) bool { return slices.Contains(ids, n.ID) })
			if len(entry.Notes) < before {
				if err := s.put(b, key, entry, queueLife); err != nil {
					return err
				}
			}
		}
		return nil
	})
}

// Waiting lists a customer's uncollected posts, oldest first, and whether an Instagram account is connected.
func (s *Store) Waiting(customer string) (entries []InboxEntry, linked bool) {
	_ = s.db.View(func(tx *bolt.Tx) error {
		b := tx.Bucket(bucketInbox)
		var senders []string
		s.get(b, "customer|"+customer, &senders)
		linked = len(senders) > 0
		for _, sender := range senders {
			for _, k := range keys(b, queuePrefix(sender)) {
				var e queued
				if s.get(b, string(k), &e) {
					for _, n := range e.Notes {
						e.Note = strings.TrimSpace(e.Note + "\n" + n.Text)
					}
					entries = append(entries, e.InboxEntry)
				}
			}
		}
		return nil
	})
	return entries, linked
}

// Keep renews a customer's connection, which otherwise ends a year after their app last asked for posts. Without
// that, an account would go on feeding a phone that's long gone.
func (s *Store) Keep(customer string) error {
	due := false
	_ = s.db.View(func(tx *bolt.Tx) error {
		var e envelope
		if raw := tx.Bucket(bucketInbox).Get([]byte("customer|" + customer)); raw != nil && json.Unmarshal(raw, &e) == nil {
			left := e.Expires.Sub(s.Now())
			due = left > 0 && (left < linkLife-24*time.Hour || left > linkLife)
		}
		return nil
	})
	if !due {
		return nil
	}
	return s.db.Update(func(tx *bolt.Tx) error {
		b := tx.Bucket(bucketInbox)
		var senders []string
		if !s.get(b, "customer|"+customer, &senders) {
			return nil
		}
		return s.saveSenders(b, customer, senders)
	})
}

// Collected deletes posts the customer's phone has stored. Only their own can be deleted.
func (s *Store) Collected(customer string, ids []string) error {
	return s.db.Update(func(tx *bolt.Tx) error {
		b := tx.Bucket(bucketInbox)
		var senders []string
		s.get(b, "customer|"+customer, &senders)
		for _, sender := range senders {
			for _, k := range keys(b, queuePrefix(sender)) {
				if key := string(k); slices.Contains(ids, key[strings.LastIndex(key, "|")+1:]) {
					if err := b.Delete(k); err != nil {
						return err
					}
				}
			}
		}
		return nil
	})
}
