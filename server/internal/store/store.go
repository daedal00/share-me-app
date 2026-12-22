// Package store keeps shared extraction results and usage counters in one embedded file (bbolt),
// so neither is lost on restart. It is safe for concurrent use by one server process.
package store

import (
	"bytes"
	"encoding/json"
	"errors"
	"slices"
	"sync"
	"time"

	bolt "go.etcd.io/bbolt"
)

var (
	bucketCache = []byte("cache")
	bucketUsage = []byte("usage")
)

const (
	maxValue = 128 << 10 // one cached result
	maxCache = 512 << 20 // all of them
)

type Store struct {
	db  *bolt.DB
	Now func() time.Time
	// MaxCache is how many bytes of results are kept. Past it new ones aren't, until Sweep makes room, so the
	// cache can never fill the disk that counters and waiting posts are on.
	MaxCache int

	mu     sync.Mutex
	cached int // bytes in the cache now
}

func Open(path string) (*Store, error) {
	db, err := bolt.Open(path, 0o600, &bolt.Options{Timeout: 5 * time.Second})
	if err != nil {
		return nil, err
	}
	err = db.Update(func(tx *bolt.Tx) error {
		for _, b := range [][]byte{bucketCache, bucketUsage, bucketInbox} {
			if _, err := tx.CreateBucketIfNotExists(b); err != nil {
				return err
			}
		}
		return nil
	})
	if err != nil {
		_ = db.Close()
		return nil, err
	}
	s := &Store{db: db, Now: time.Now, MaxCache: maxCache}
	err = db.View(func(tx *bolt.Tx) error {
		return tx.Bucket(bucketCache).ForEach(func(k, v []byte) error {
			s.cached += len(k) + len(v)
			return nil
		})
	})
	if err != nil {
		_ = db.Close()
		return nil, err
	}
	return s, nil
}

func (s *Store) Close() error { return s.db.Close() }

type envelope struct {
	Expires time.Time       `json:"e"`
	Value   json.RawMessage `json:"v"`
}

// Get decodes the unexpired value for key into out.
func (s *Store) Get(key string, out any) bool {
	found := false
	_ = s.db.View(func(tx *bolt.Tx) error {
		var e envelope
		raw := tx.Bucket(bucketCache).Get([]byte(key))
		if raw == nil || json.Unmarshal(raw, &e) != nil || s.Now().After(e.Expires) {
			return nil
		}
		found = json.Unmarshal(e.Value, out) == nil
		return nil
	})
	return found
}

// ErrFull means a result wasn't kept because it, or the cache, is too big.
var ErrFull = errors.New("no room in the cache")

func (s *Store) Put(key string, value any, ttl time.Duration) error {
	v, err := json.Marshal(value)
	if err != nil {
		return err
	}
	raw, err := json.Marshal(envelope{Expires: s.Now().Add(ttl), Value: v})
	if err != nil {
		return err
	}
	size := len(key) + len(raw)
	if size > maxValue {
		return ErrFull
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	err = s.db.Update(func(tx *bolt.Tx) error {
		b := tx.Bucket(bucketCache)
		if old := b.Get([]byte(key)); old != nil {
			size -= len(key) + len(old)
		}
		if size > 0 && s.cached+size > s.MaxCache {
			return ErrFull
		}
		return b.Put([]byte(key), raw)
	})
	if err == nil {
		s.cached += size
	}
	return err
}

// ErrLimit means a usage counter is at its limit.
var ErrLimit = errors.New("usage limit reached")

type counter struct {
	N       int       `json:"n"`
	Expires time.Time `json:"e"`
}

// Reserve atomically adds one use to key unless it is already at limit, and returns uses left.
// Counters disappear after expires.
func (s *Store) Reserve(key string, limit int, expires time.Time) (remaining int, err error) {
	err = s.db.Update(func(tx *bolt.Tx) error {
		b := tx.Bucket(bucketUsage)
		var c counter
		if raw := b.Get([]byte(key)); raw != nil {
			_ = json.Unmarshal(raw, &c)
		}
		if c.N >= limit {
			return ErrLimit
		}
		c.N++
		c.Expires = expires
		remaining = limit - c.N
		raw, err := json.Marshal(c)
		if err != nil {
			return err
		}
		return b.Put([]byte(key), raw)
	})
	return remaining, err
}

// Refund undoes one Reserve, for calls that failed.
func (s *Store) Refund(key string) error {
	return s.db.Update(func(tx *bolt.Tx) error {
		b := tx.Bucket(bucketUsage)
		var c counter
		raw := b.Get([]byte(key))
		if raw == nil || json.Unmarshal(raw, &c) != nil || c.N == 0 {
			return nil
		}
		c.N--
		raw, err := json.Marshal(c)
		if err != nil {
			return err
		}
		return b.Put([]byte(key), raw)
	})
}

// Used reports the current count for key.
func (s *Store) Used(key string) int {
	var c counter
	_ = s.db.View(func(tx *bolt.Tx) error {
		if raw := tx.Bucket(bucketUsage).Get([]byte(key)); raw != nil {
			_ = json.Unmarshal(raw, &c)
		}
		return nil
	})
	return c.N
}

// Sweep deletes expired cache entries and counters. If the cache is nearly full it also drops the results that
// would expire soonest.
func (s *Store) Sweep() error {
	now := s.Now()
	s.mu.Lock()
	defer s.mu.Unlock()
	cached := 0
	err := s.db.Update(func(tx *bolt.Tx) error {
		cached = 0
		type entry struct {
			key     []byte
			size    int
			expires time.Time
		}
		var live []entry
		for _, name := range [][]byte{bucketCache, bucketUsage, bucketInbox} {
			b := tx.Bucket(name)
			var dead [][]byte
			_ = b.ForEach(func(k, v []byte) error {
				var e struct {
					Expires time.Time `json:"e"`
				}
				if json.Unmarshal(v, &e) != nil || now.After(e.Expires) {
					dead = append(dead, append([]byte(nil), k...))
				} else if bytes.Equal(name, bucketCache) {
					live = append(live, entry{append([]byte(nil), k...), len(k) + len(v), e.Expires})
					cached += len(k) + len(v)
				}
				return nil
			})
			for _, k := range dead {
				if err := b.Delete(k); err != nil {
					return err
				}
			}
		}
		if room := s.MaxCache / 10 * 9; cached > room {
			slices.SortFunc(live, func(a, b entry) int { return a.expires.Compare(b.expires) })
			for _, e := range live {
				if cached <= room {
					break
				}
				if err := tx.Bucket(bucketCache).Delete(e.key); err != nil {
					return err
				}
				cached -= e.size
			}
		}
		return nil
	})
	if err == nil {
		s.cached = cached
	}
	return err
}
