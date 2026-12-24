package shared

import (
	"crypto/subtle"
	"encoding/json"
	"time"

	bolt "go.etcd.io/bbolt"
)

// Invite is a new way in for one person. The phone chooses the ID, and sends only a hash of the join token.
type Invite struct {
	ID        string `json:"id"`
	JoinHash  string `json:"joinHash"` // SHA-256 of the join token as it's sent
	Greeting  string `json:"greeting"` // for whoever looks
	Welcome   string `json:"welcome"`  // for whoever joins
	KeyNumber int64  `json:"keyNumber"`
}

// AddInvite opens an invite, for the owner. Asking again with the same one is fine.
func (s *Store) AddInvite(who Who, in Invite) (expires time.Time, err error) {
	if !ValidID(in.ID) || !ValidToken(in.JoinHash) || !validMessage(in.Greeting, maxInvite) || !validMessage(in.Welcome, maxInvite) {
		return expires, ErrBad
	}
	err = s.change(who, true, func(tx *bolt.Tx, b *bolt.Bucket, m *meta, _ string) error {
		if m.Run != s.run {
			return ErrWaiting
		}
		if in.KeyNumber != m.KeyNumber || m.NeedsKeys {
			return ErrOldKey
		}
		if s.used(tx) >= s.MaxTotal {
			return ErrNoRoom
		}
		open := b.Bucket(bucketOpen)
		if tx.Bucket(bucketInvites).Get([]byte(in.ID)) != nil {
			var same invite
			if get(open, in.ID, &same) && string(same.Hash) == in.JoinHash && same.UsedBy == "" && same.Run == s.run {
				expires = same.Expires
				return nil
			}
			return ErrTaken
		}
		waiting := 0
		_ = open.ForEach(func(_, v []byte) error {
			var i invite
			if json.Unmarshal(v, &i) == nil && i.UsedBy == "" && i.Run == s.run && s.Now().Before(i.Expires) {
				waiting++
			}
			return nil
		})
		if waiting >= MaxInvites {
			return ErrTooMany
		}
		expires = s.Now().Add(InviteLife).UTC().Truncate(time.Second)
		if err := tx.Bucket(bucketInvites).Put([]byte(in.ID), []byte(who.Collection)); err != nil {
			return err
		}
		return put(open, in.ID, invite{Hash: []byte(in.JoinHash), Greeting: in.Greeting, Welcome: in.Welcome, Expires: expires, Run: s.run})
	})
	return expires, err
}

// CancelInvite closes an invite, whether or not it was still open.
func (s *Store) CancelInvite(who Who, id string) error {
	return s.change(who, true, func(tx *bolt.Tx, b *bolt.Bucket, _ *meta, _ string) error {
		if !ValidID(id) || b.Bucket(bucketOpen).Get([]byte(id)) == nil {
			return nil
		}
		return cancelInvite(tx, b, id)
	})
}

func cancelInvite(tx *bolt.Tx, b *bolt.Bucket, id string) error {
	if err := b.Bucket(bucketOpen).Delete([]byte(id)); err != nil {
		return err
	}
	return tx.Bucket(bucketInvites).Delete([]byte(id))
}

func cancelInvites(tx *bolt.Tx, b *bolt.Bucket) error {
	return cancelSome(tx, b, func(invite) bool { return true })
}

// cancelOpenInvites leaves the used ones: whoever used one may still have to ask for its keys again.
func cancelOpenInvites(tx *bolt.Tx, b *bolt.Bucket) error {
	return cancelSome(tx, b, func(i invite) bool { return i.UsedBy == "" })
}

func cancelSome(tx *bolt.Tx, b *bolt.Bucket, goes func(invite) bool) error {
	var ids []string
	_ = b.Bucket(bucketOpen).ForEach(func(k, v []byte) error {
		var i invite
		if json.Unmarshal(v, &i) != nil || goes(i) {
			ids = append(ids, string(k))
		}
		return nil
	})
	for _, id := range ids {
		if err := cancelInvite(tx, b, id); err != nil {
			return err
		}
	}
	return nil
}

// findInvite gives the same answer for an invite that isn't there, has expired, or belongs to another token. One from
// before a restore counts as gone: it may have been used since.
func (s *Store) findInvite(tx *bolt.Tx, id, joinToken string) (*bolt.Bucket, invite, error) {
	var i invite
	if !ValidID(id) || !ValidToken(joinToken) {
		return nil, i, ErrNotFound
	}
	collection := string(tx.Bucket(bucketInvites).Get([]byte(id)))
	if collection == "" {
		return nil, i, ErrNotFound
	}
	b := tx.Bucket(bucketCollections).Bucket([]byte(collection))
	if b == nil || !get(b.Bucket(bucketOpen), id, &i) || i.Run != s.run || !s.Now().Before(i.Expires) ||
		subtle.ConstantTimeCompare(i.Hash, []byte(encode(hash(joinToken)))) != 1 {
		return nil, i, ErrNotFound
	}
	return b, i, nil
}

// Look shows an invite's greeting and nothing else. It doesn't use the invite up.
func (s *Store) Look(id, joinToken string) (greeting string, expires time.Time, err error) {
	err = s.db.View(func(tx *bolt.Tx) error {
		_, i, err := s.findInvite(tx, id, joinToken)
		if err == nil && i.UsedBy != "" {
			err = ErrUsed
		}
		greeting, expires = i.Greeting, i.Expires
		return err
	})
	return greeting, expires, err
}

// Join uses up an invite and adds the member in one step, and only then hands out the welcome, which has the keys.
// The same person can ask again: the first reply may have been lost.
func (s *Store) Join(id, joinToken, member, token string) (welcome string, err error) {
	if !ValidID(member) || !ValidToken(token) {
		return "", ErrBad
	}
	err = s.db.Update(func(tx *bolt.Tx) error {
		b, i, err := s.findInvite(tx, id, joinToken)
		if err != nil {
			return err
		}
		var m meta
		if !get(b, string(keyMeta), &m) {
			return errDamaged
		}
		if i.UsedBy != "" {
			if i.UsedBy == member && subtle.ConstantTimeCompare(m.Members[member].Hash, hash(token)) == 1 {
				welcome = i.Welcome
				return nil
			}
			return ErrUsed
		}
		_, isHere := m.Members[member]
		_, wasHere := m.Gone[member]
		if isHere || wasHere || holder(m.Members, hash(token)) != "" || holder(m.Gone, hash(token)) != "" {
			return ErrTaken
		}
		if len(m.Members) >= MaxMembers {
			return ErrFull
		}
		m.Members[member] = person{Hash: hash(token), At: s.Now()}
		m.Opened = s.Now()
		i.UsedBy = member
		if err := put(b.Bucket(bucketOpen), id, i); err != nil {
			return err
		}
		welcome = i.Welcome
		return put(b, string(keyMeta), m)
	})
	if err != nil {
		return "", err
	}
	return welcome, nil
}
