package shared

import (
	"encoding/json"
	"errors"
	"slices"
	"strings"
	"time"

	bolt "go.etcd.io/bbolt"
)

func hasPrefix(b []byte, prefix string) bool { return strings.HasPrefix(string(b), prefix) }

// Change is a record with its place in the order.
type Change struct {
	Number int64  `json:"number"`
	Record Record `json:"record"`
}

// Page is what ShareMeKit's SharedPage reads.
type Page struct {
	Run       string   `json:"run"`
	KeyNumber int64    `json:"keyNumber"`
	Keys      string   `json:"keys,omitempty"`
	After     int64    `json:"after"`
	Last      int64    `json:"last"`
	HasMore   bool     `json:"hasMore"`
	IsFull    bool     `json:"isFull"`
	IsWaiting bool     `json:"isWaiting"`           // for the owner's phone to confirm the keys after a restore
	Forgotten int64    `json:"forgotten"`           // the last removal that's no longer known
	NeedsKeys bool     `json:"needsKeys,omitempty"` // only for the owner, until the keys change
	Members   []string `json:"members"`
	Changes   []Change `json:"changes"`
	// IsAhead means that the phone has had more than there is. It takes a restore that nobody told the server about.
	IsAhead bool `json:"-"`
}

// Position is how far a phone has got.
type Position struct {
	After int64
	// Run is the run it knows, or empty.
	Run string
	// Forgotten is what the page said when the phone last began at zero. If that hasn't changed, it has missed nothing,
	// though it may still be before that number.
	Forgotten int64
}

// Changes gives what was accepted after a number.
func (s *Store) Changes(who Who, at Position) (*Page, error) {
	after := at.After
	if after < 0 {
		return nil, ErrBad
	}
	var page *Page
	isUnused := false
	err := s.db.View(func(tx *bolt.Tx) error {
		b, m, member, err := s.find(tx, who)
		if err != nil {
			return err
		}
		isUnused = s.Now().After(m.Opened.Add(24 * time.Hour))
		isFull := after > 0 && after < m.Swept && at.Forgotten != m.Swept
		if isFull {
			after = 0
		}
		page = &Page{Run: s.run, KeyNumber: m.KeyNumber, Keys: string(b.Bucket(bucketKeys).Get([]byte(member))), After: after, Last: max(m.Last, after),
			IsFull: isFull, IsWaiting: m.Run != s.run, Forgotten: m.Swept, NeedsKeys: m.NeedsKeys && member == m.Owner,
			IsAhead: after > m.Last && at.Run == s.run, Members: []string{}, Changes: []Change{}}
		for id := range m.Members {
			page.Members = append(page.Members, id)
		}
		slices.Sort(page.Members)

		order, records, size := b.Bucket(bucketOrder).Cursor(), b.Bucket(bucketRecords), 0
		for k, slot := order.Seek(number(after + 1)); k != nil; k, slot = order.Next() {
			raw := records.Get(slot)
			if len(page.Changes) > 0 && (len(page.Changes) >= s.PageRecords || size+len(raw) > pageBytes) {
				page.HasMore = true
				page.Last = page.Changes[len(page.Changes)-1].Number
				break
			}
			var r stored
			if json.Unmarshal(raw, &r) != nil {
				return errDamaged
			}
			size += len(raw)
			page.Changes = append(page.Changes, Change{r.Number, r.Record})
		}
		return nil
	})
	if err != nil {
		return nil, err
	}
	if isUnused {
		err = s.change(who, false, func(_ *bolt.Tx, _ *bolt.Bucket, m *meta, _ string) error {
			m.Opened = s.Now()
			return nil
		})
	}
	return page, err
}

// Result says how many of a batch the server now has. Refused is about the one after those: it will never be taken,
// and nothing after it was looked at, so the phone knows that one is missing. If there are fewer and none was refused, there
// was no room for the next one: send the rest later.
type Result struct {
	Accepted int    `json:"accepted"`
	Refused  string `json:"refused,omitempty"`
	Number   int64  `json:"number"`
}

// Write takes a batch of records, oldest first.
func (s *Store) Write(who Who, raw []json.RawMessage) (result Result, err error) {
	err = s.change(who, false, func(tx *bolt.Tx, b *bolt.Bucket, m *meta, member string) error {
		if m.Run != s.run {
			return ErrWaiting
		}
		if s.Now().Before(m.Paused[member]) {
			return ErrPaused
		}
		result = Result{}
		isFull := s.used(tx) >= s.MaxTotal
		for _, raw := range raw {
			r, ok := parseRecord(raw)
			if !ok {
				result.Refused = "bad_record"
				break
			}
			if r.KeyNumber != m.KeyNumber {
				return ErrOldKey // none of the batch: the phone encrypts it again
			}
			reason, err := m.write(b, r, who.Collection, member, s.Now(), isFull)
			if errors.Is(err, ErrNoRoom) && result.Accepted > 0 {
				break
			}
			if err != nil {
				return err
			}
			if reason != "" {
				result.Refused = reason
				break
			}
			result.Accepted++
		}
		result.Number = m.Last
		m.Opened = s.Now()
		return nil
	})
	return result, err
}

func (m *meta) write(b *bolt.Bucket, r Record, collection, member string, now time.Time, isFull bool) (reason string, err error) {
	if r.Author != member || (r.Kind == "member" && r.Subject != member) || (r.Kind == "info" && (member != m.Owner || r.Subject != collection)) {
		return "not_allowed", nil
	}
	if r.Count <= m.Counts[member][r.Installation] {
		return "", nil // sent again because the reply got lost
	}
	records := b.Bucket(bucketRecords)
	var before stored
	exists := get(records, r.slot(), &before)
	if r.Kind == "save" && exists && before.Record.Author != member {
		return "not_allowed", nil
	}
	// Only a save can be removed. With another subject the mark means nothing, or it could hide a person or a new name.
	isRemoved := (r.Kind == "save" || r.Kind == "done") && records.Get([]byte("removed/"+r.Subject)) != nil
	if !exists && !isRemoved && ((r.Kind == "save" && m.Saves >= maxSaves) || (r.Kind == "done" && m.Done >= maxDone)) {
		return "full", nil
	}
	if isFull && !isRemoved && (r.Kind != "removed" || (!exists && records.Get([]byte("save/"+r.Subject)) == nil)) {
		if r.Kind == "save" || r.Kind == "done" {
			return "full", nil // not "try later": a removal may be waiting behind it
		}
		return "", ErrNoRoom
	}
	if m.Counts[member] == nil {
		m.Counts[member] = map[string]int64{}
	}
	if _, known := m.Counts[member][r.Installation]; !known && len(m.Counts[member]) >= maxPhones {
		return "full", nil
	}
	m.Counts[member][r.Installation] = r.Count
	if isRemoved {
		return "", nil // removal is final
	}
	if r.Kind == "removed" {
		for _, slot := range []string{"save/" + r.Subject, "done/" + r.Subject} {
			if err := m.take(b, slot); err != nil {
				return "", err
			}
		}
		if !exists && m.Marks >= maxMarks {
			extra := m.Marks - maxMarks + maxMarks/10
			if err := m.forgetMarks(b, func(time.Time) bool { extra--; return extra >= 0 }); err != nil {
				return "", err
			}
		}
	}
	if err := m.take(b, r.slot()); err != nil {
		return "", err
	}
	m.Last++
	m.count(r.Kind, 1)
	return "", errors.Join(put(records, r.slot(), stored{m.Last, now, r}), b.Bucket(bucketOrder).Put(number(m.Last), []byte(r.slot())))
}

// take deletes whatever is in a slot.
func (m *meta) take(b *bolt.Bucket, slot string) error {
	var old stored
	if !get(b.Bucket(bucketRecords), slot, &old) {
		return nil
	}
	m.count(old.Record.Kind, -1)
	return errors.Join(b.Bucket(bucketRecords).Delete([]byte(slot)), b.Bucket(bucketOrder).Delete(number(old.Number)))
}

func (m *meta) count(kind string, by int) {
	switch kind {
	case "save":
		m.Saves += by
	case "done":
		m.Done += by
	case "removed":
		m.Marks += by
	}
}
