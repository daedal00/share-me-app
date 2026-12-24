// Package shared passes encrypted changes between the phones in a shared collection. It puts them in order and decides
// who may write, and can't read any of them. It has its own database file, so nothing else can fill it.
//
// Nothing here may log or return an error that names a collection, an invite, a person or a token.
package shared

import (
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"errors"
	"maps"
	"os"
	"slices"
	"time"

	bolt "go.etcd.io/bbolt"
)

const (
	MaxMembers  = 6
	MaxInvites  = 5
	InviteLife  = 7 * 24 * time.Hour
	markLife    = 180 * 24 * time.Hour // for removals, people who left and collections that ended
	pauseLife   = 10 * time.Minute
	unusedLife  = 365 * 24 * time.Hour
	maxSaves    = 200
	maxDone     = 400   // more than saves: after a restore it can arrive before the save it's about
	maxMarks    = 2_000 // of removed saves
	maxPhones   = 100   // for each member
	maxFile     = 1 << 30
	maxTotal    = 2 << 30
	pageRecords = 100
	pageBytes   = 512 << 10
)

var (
	// ErrNotFound is the one answer for a collection that isn't there, one that's long gone, and a wrong token.
	ErrNotFound = errors.New("not found")
	// The next three are only for people who were in the collection.
	ErrRemoved = errors.New("removed from the collection")
	ErrLeft    = errors.New("left the collection")
	ErrEnded   = errors.New("the collection has ended")

	ErrNotOwner = errors.New("only the owner can do this")
	ErrBad      = errors.New("not a valid request")
	ErrOldKey   = errors.New("the key has changed")
	ErrChanged  = errors.New("something changed meanwhile")
	ErrWaiting  = errors.New("waiting for the owner's phone after a restore")
	ErrPaused   = errors.New("paused by the owner")
	ErrTaken    = errors.New("already in use")
	ErrTooMany  = errors.New("too many open invites")
	ErrFull     = errors.New("the collection is full")
	ErrUsed     = errors.New("this invite was already used")
	ErrNoRoom   = errors.New("no room on the server")
	errDamaged  = errors.New("unreadable shared database")
)

var (
	bucketCollections = []byte("collections") // ID → a bucket: "meta", and the four below
	bucketInvites     = []byte("invites")     // invite ID → collection ID
	bucketEnded       = []byte("ended")       // collection ID → ended
	bucketServer      = []byte("server")

	bucketRecords = []byte("records") // slot → stored
	bucketOrder   = []byte("order")   // number → slot
	bucketKeys    = []byte("keys")    // member → the latest keys, encrypted for them
	bucketOpen    = []byte("open")    // invite ID → invite

	keyMeta     = []byte("meta")
	keyRun      = []byte("run")
	keyBackup   = []byte("backup")
	keyRestored = []byte("restored")
)

type Store struct {
	db  *bolt.DB
	Now func() time.Time
	// MaxFile is how big the file may get before there are no new collections. Existing ones keep working.
	MaxFile int64
	// MaxTotal is how big it may get before those stop too. They can still remove things, leave, change keys and stop
	// sharing. The disk also has the main database, so it must never fill.
	MaxTotal int64
	// PageRecords is how many records one reply has at most.
	PageRecords int
	// Important gets a value, if it has room, when someone's access ends or keys change. A restore from before that would
	// undo it, so it's worth a backup at once.
	Important chan struct{}
	run       string
}

type person struct {
	Hash []byte    `json:"hash"` // of their token
	At   time.Time `json:"at"`
	Left bool      `json:"left,omitempty"` // by themselves
}

type meta struct {
	Owner     string                      `json:"owner"`
	KeyNumber int64                       `json:"keyNumber"`
	Last      int64                       `json:"last"`
	Members   map[string]person           `json:"members"`
	Gone      map[string]person           `json:"gone"`
	Counts    map[string]map[string]int64 `json:"counts"`
	Paused    map[string]time.Time        `json:"paused"` // until when they can't write
	Saves     int                         `json:"saves"`
	Done      int                         `json:"done"`
	Marks     int                         `json:"marks"`
	// Swept is the latest removal that has been forgotten. A phone that hasn't got that far needs a full copy.
	Swept int64 `json:"swept"`
	// Run is the server's run when the owner's phone last confirmed the keys. If it isn't the current one, a backup
	// was restored since, and someone who had been removed may be back in.
	Run    string    `json:"run"`
	Opened time.Time `json:"opened"`
	// NeedsKeys means that someone who had the latest keys may have gone. The owner's phone may never have seen them.
	NeedsKeys bool `json:"needsKeys,omitempty"`
}

type stored struct {
	Number int64     `json:"number"`
	At     time.Time `json:"at"`
	Record Record    `json:"record"`
}

type invite struct {
	Hash     []byte    `json:"hash"` // of the join token
	Greeting string    `json:"greeting"`
	Welcome  string    `json:"welcome"`
	Expires  time.Time `json:"expires"`
	UsedBy   string    `json:"usedBy,omitempty"`
	Run      string    `json:"run"`
}

type ended struct {
	Hashes [][]byte  `json:"hashes"`
	At     time.Time `json:"at"`
}

// Open opens or creates the database. A file made by Backup starts a new run, and so does a restored label that
// isn't the one from last time, for backups made some other way.
func Open(path, restored string) (*Store, error) {
	db, err := bolt.Open(path, 0o600, &bolt.Options{Timeout: 5 * time.Second})
	if err != nil {
		return nil, err
	}
	s := &Store{db: db, Now: time.Now, MaxFile: maxFile, MaxTotal: maxTotal, PageRecords: pageRecords, Important: make(chan struct{}, 1)}
	err = db.Update(func(tx *bolt.Tx) error {
		for _, name := range [][]byte{bucketCollections, bucketInvites, bucketEnded, bucketServer} {
			if _, err := tx.CreateBucketIfNotExists(name); err != nil {
				return err
			}
		}
		b := tx.Bucket(bucketServer)
		s.run = string(b.Get(keyRun))
		if s.run != "" && b.Get(keyBackup) == nil && (restored == "" || restored == string(b.Get(keyRestored))) {
			return nil
		}
		s.run = randomID()
		return errors.Join(b.Put(keyRun, []byte(s.run)), b.Delete(keyBackup), b.Put(keyRestored, []byte(restored)))
	})
	if err != nil {
		_ = db.Close()
		return nil, err
	}
	return s, nil
}

func (s *Store) Close() error { return s.db.Close() }

// Backup writes a copy that knows it is one. Copying the live file any other way can catch it half written, and takes
// along what was erased: the database only marks that space as free.
func (s *Store) Backup(path string) (err error) {
	// Compact finishes reading before it has written everything, so it may only read a file that nobody writes to.
	plain, part := path+".plain", path+".part"
	for _, name := range []string{plain, part} {
		_ = os.Remove(name) // left over from a stop halfway
	}
	defer func() { err = errors.Join(err, remove(plain), remove(part)) }()
	if err := s.db.View(func(tx *bolt.Tx) error { return tx.CopyFile(plain, 0o600) }); err != nil {
		return err
	}
	if err := compact(part, plain); err != nil {
		return err
	}
	return os.Rename(part, path)
}

// compact writes a copy without erased data, marks it as a copy, and checks it.
func compact(to, from string) error {
	source, err := bolt.Open(from, 0o600, &bolt.Options{Timeout: 5 * time.Second, ReadOnly: true})
	if err != nil {
		return err
	}
	defer source.Close()
	db, err := bolt.Open(to, 0o600, &bolt.Options{Timeout: 5 * time.Second})
	if err != nil {
		return err
	}
	err = bolt.Compact(db, source, 1<<20)
	if err == nil {
		err = db.Update(func(tx *bolt.Tx) error { return tx.Bucket(bucketServer).Put(keyBackup, []byte{1}) })
	}
	if err == nil {
		err = db.View(func(tx *bolt.Tx) error {
			var problems []error
			for problem := range tx.Check() { // to the end, or its goroutine never stops
				problems = append(problems, problem)
			}
			return errors.Join(problems...)
		})
	}
	return errors.Join(err, db.Close())
}

func remove(path string) error {
	if err := os.Remove(path); err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	return nil
}

func randomID() string {
	raw := make([]byte, 16)
	_, _ = rand.Read(raw) // never fails
	return encode(raw)
}

func encode(raw []byte) string { return base64.RawURLEncoding.EncodeToString(raw) }

func hash(token string) []byte {
	sum := sha256.Sum256([]byte(token))
	return sum[:]
}

// ValidToken reports whether text is 32 bytes, for member and join tokens.
func ValidToken(text string) bool { return validBytes(text, 32) }

func number(n int64) []byte { return binary.BigEndian.AppendUint64(nil, uint64(n)) }

func put(b *bolt.Bucket, key string, value any) error {
	raw, err := json.Marshal(value)
	if err != nil {
		return err
	}
	return b.Put([]byte(key), raw)
}

func get(b *bolt.Bucket, key string, out any) bool {
	raw := b.Get([]byte(key))
	return raw != nil && json.Unmarshal(raw, out) == nil
}

// Who is asking: a collection, and the token of someone in it.
type Who struct{ Collection, Token string }

// find gives the collection and the member whose token this is.
func (s *Store) find(tx *bolt.Tx, who Who) (*bolt.Bucket, meta, string, error) {
	var m meta
	if !ValidID(who.Collection) || !ValidToken(who.Token) {
		return nil, m, "", ErrNotFound
	}
	sum := hash(who.Token)
	b := tx.Bucket(bucketCollections).Bucket([]byte(who.Collection))
	if b == nil {
		var e ended
		if get(tx.Bucket(bucketEnded), who.Collection, &e) && s.Now().Before(e.At.Add(markLife)) {
			for _, h := range e.Hashes {
				if subtle.ConstantTimeCompare(h, sum) == 1 {
					return nil, m, "", ErrEnded
				}
			}
		}
		return nil, m, "", ErrNotFound
	}
	if !get(b, string(keyMeta), &m) {
		return nil, m, "", errDamaged
	}
	member := holder(m.Members, sum)
	if member == "" {
		if gone := holder(m.Gone, sum); gone != "" && s.Now().Before(m.Gone[gone].At.Add(markLife)) {
			if m.Gone[gone].Left {
				return nil, m, "", ErrLeft
			}
			return nil, m, "", ErrRemoved
		}
		return nil, m, "", ErrNotFound
	}
	return b, m, member, nil
}

func holder(people map[string]person, sum []byte) (found string) {
	for id, p := range people {
		if subtle.ConstantTimeCompare(p.Hash, sum) == 1 {
			found = id
		}
	}
	return found
}

// Member says who a token belongs to.
func (s *Store) Member(who Who) (member string, isOwner bool, err error) {
	err = s.db.View(func(tx *bolt.Tx) error {
		_, m, id, err := s.find(tx, who)
		member, isOwner = id, id == m.Owner
		return err
	})
	return member, isOwner, err
}

func (s *Store) tellImportant(err error) error {
	if err == nil {
		select {
		case s.Important <- struct{}{}:
		default:
		}
	}
	return err
}

// change runs work on a collection and stores what it did to m, all or nothing.
func (s *Store) change(who Who, ownerOnly bool, work func(tx *bolt.Tx, b *bolt.Bucket, m *meta, member string) error) error {
	return s.db.Update(func(tx *bolt.Tx) error {
		b, m, member, err := s.find(tx, who)
		if err != nil {
			return err
		}
		if ownerOnly && member != m.Owner {
			return ErrNotOwner
		}
		if err := work(tx, b, &m, member); err != nil {
			return err
		}
		return put(b, string(keyMeta), m)
	})
}

// Create starts a collection with its owner as the only member. Asking again with the same token is fine: the first
// reply may have been lost.
func (s *Store) Create(who Who, owner string) error {
	if !ValidID(who.Collection) || !ValidToken(who.Token) || !ValidID(owner) {
		return ErrBad
	}
	return s.db.Update(func(tx *bolt.Tx) error {
		all := tx.Bucket(bucketCollections)
		if all.Bucket([]byte(who.Collection)) != nil || tx.Bucket(bucketEnded).Get([]byte(who.Collection)) != nil {
			if _, m, member, err := s.find(tx, who); err == nil && member == owner && m.Owner == owner {
				return nil
			}
			return ErrTaken
		}
		if s.used(tx) >= s.MaxFile {
			return ErrNoRoom
		}
		b, err := all.CreateBucket([]byte(who.Collection))
		if err != nil {
			return err
		}
		for _, name := range [][]byte{bucketRecords, bucketOrder, bucketKeys, bucketOpen} {
			if _, err := b.CreateBucket(name); err != nil {
				return err
			}
		}
		now := s.Now()
		return put(b, string(keyMeta), meta{Owner: owner, KeyNumber: 1, Run: s.run, Opened: now, Members: map[string]person{owner: {Hash: hash(who.Token), At: now}},
			Gone: map[string]person{}, Counts: map[string]map[string]int64{}, Paused: map[string]time.Time{}})
	})
}

// used leaves out what was erased: the file never shrinks, but that space is used again.
func (s *Store) used(tx *bolt.Tx) int64 {
	stats := s.db.Stats()
	return tx.Size() - int64((stats.FreePageN+stats.PendingPageN)*s.db.Info().PageSize)
}

// Used is how much of MaxFile is taken.
func (s *Store) Used() (used int64) {
	_ = s.db.View(func(tx *bolt.Tx) error {
		used = s.used(tx)
		return nil
	})
	return used
}

// End erases everything, and leaves a mark so the others' phones can say so.
func (s *Store) End(who Who) error {
	return s.tellImportant(s.db.Update(func(tx *bolt.Tx) error {
		b, m, member, err := s.find(tx, who)
		if err != nil {
			return err
		}
		if member != m.Owner {
			return ErrNotOwner
		}
		return s.erase(tx, b, who.Collection, &m)
	}))
}

func (s *Store) erase(tx *bolt.Tx, b *bolt.Bucket, collection string, m *meta) error {
	if err := cancelInvites(tx, b); err != nil {
		return err
	}
	e := ended{At: s.Now()}
	for _, p := range m.Members {
		e.Hashes = append(e.Hashes, p.Hash)
	}
	return errors.Join(tx.Bucket(bucketCollections).DeleteBucket([]byte(collection)), put(tx.Bucket(bucketEnded), collection, e))
}

// Leave ends one person's access at once. Their phone sends whatever it wants removed first. The owner can't leave,
// because nobody else could remove anyone; they can stop sharing.
func (s *Store) Leave(who Who) error {
	return s.tellImportant(s.change(who, false, func(tx *bolt.Tx, b *bolt.Bucket, m *meta, member string) error {
		if member == m.Owner {
			return ErrBad
		}
		m.NeedsKeys = true
		return errors.Join(m.drop(b, member, s.Now(), true), cancelOpenInvites(tx, b))
	}))
}

// Remove ends someone's access without new keys, for when there have been too many key changes for another. The owner's
// phone then offers a new collection.
func (s *Store) Remove(who Who, person string) error {
	return s.tellImportant(s.change(who, true, func(tx *bolt.Tx, b *bolt.Bucket, m *meta, owner string) error {
		if person == owner || !ValidID(person) {
			return ErrBad
		}
		if _, ok := m.Members[person]; !ok {
			return nil
		}
		m.NeedsKeys = true
		return errors.Join(m.drop(b, person, s.Now(), false), cancelInvites(tx, b))
	}))
}

// Pause stops someone from writing for a few minutes, so they can't hold up their own removal by writing all the time.
func (s *Store) Pause(who Who, person string) error {
	return s.change(who, true, func(_ *bolt.Tx, _ *bolt.Bucket, m *meta, owner string) error {
		if _, ok := m.Members[person]; !ok || person == owner {
			return ErrBad
		}
		m.Paused[person] = s.Now().Add(pauseLife)
		return nil
	})
}

// Confirm says, after a restore, that the owner's phone knows of no later keys than these. Only then is anything else
// taken, because someone who was removed may be back in. New keys come next: someone may have joined after the backup
// and gone again, and nobody would know.
func (s *Store) Confirm(who Who, keyNumber int64) error {
	return s.change(who, true, func(_ *bolt.Tx, _ *bolt.Bucket, m *meta, _ string) error {
		if keyNumber != m.KeyNumber {
			return ErrOldKey
		}
		m.Run, m.NeedsKeys = s.run, true
		return nil
	})
}

func (m *meta) drop(b *bolt.Bucket, member string, now time.Time, left bool) error {
	m.Gone[member] = person{Hash: m.Members[member].Hash, At: now, Left: left}
	delete(m.Members, member)
	delete(m.Counts, member)
	delete(m.Paused, member)
	return b.Bucket(bucketKeys).Delete([]byte(member))
}

// KeyChange is the owner's new keys, encrypted for each person who stays.
type KeyChange struct {
	KeyNumber int64             `json:"keyNumber"`
	Position  int64             `json:"position"` // how far the owner's phone had got
	Remove    []string          `json:"remove"`
	Messages  map[string]string `json:"messages"`
	// IsRepeat is for after a restore: the server had this change, or may have had it, and lost it.
	IsRepeat bool `json:"isRepeat"`
}

// ChangeKeys removes people and hands out new keys in one step. Everyone who's in must be either in Messages or in
// Remove, so nobody who just joined is dropped by accident. Key numbers may be skipped: someone may already have the ones
// in between.
//
// A repeat is always taken if its number is higher, even when an older phone of the owner's has confirmed the older keys.
// Whoever isn't in it goes, because they were removed or came in with keys that are no longer good.
func (s *Store) ChangeKeys(who Who, c KeyChange) error {
	if len(c.Messages) == 0 || len(c.Messages) > MaxMembers {
		return ErrBad
	}
	for id, message := range c.Messages {
		if !ValidID(id) || !validMessage(message, maxKeys) {
			return ErrBad
		}
	}
	return s.tellImportant(s.change(who, true, func(tx *bolt.Tx, b *bolt.Bucket, m *meta, owner string) error {
		if _, ok := c.Messages[owner]; !ok {
			return ErrBad
		}
		for _, id := range c.Remove {
			if _, stays := c.Messages[id]; stays {
				return ErrBad
			}
		}
		if c.KeyNumber <= m.KeyNumber {
			return ErrOldKey
		}
		if !c.IsRepeat {
			if m.Run != s.run {
				return ErrWaiting
			}
			if c.Position != m.Last {
				return ErrChanged // the owner hasn't seen the last things the people leaving wrote
			}
			for id := range c.Messages {
				if _, ok := m.Members[id]; !ok {
					return ErrChanged // someone left meanwhile
				}
			}
			for id := range m.Members {
				if _, stays := c.Messages[id]; !stays && !slices.Contains(c.Remove, id) {
					return ErrChanged // someone joined meanwhile
				}
			}
		}
		for id := range maps.Clone(m.Members) {
			message, stays := c.Messages[id]
			var err error
			if stays {
				err = b.Bucket(bucketKeys).Put([]byte(id), []byte(message))
			} else {
				err = m.drop(b, id, s.Now(), false)
			}
			if err != nil {
				return err
			}
		}
		m.KeyNumber, m.Run, m.NeedsKeys = c.KeyNumber, s.run, c.IsRepeat // these aren't new, see Confirm
		return cancelInvites(tx, b)
	}))
}

// Sweep forgets what has been kept long enough. Each collection is its own transaction, so nobody waits long.
func (s *Store) Sweep() error {
	now := s.Now()
	var ids []string
	err := s.db.Update(func(tx *bolt.Tx) error {
		var old [][]byte
		_ = tx.Bucket(bucketEnded).ForEach(func(k, v []byte) error {
			var e ended
			if json.Unmarshal(v, &e) != nil || now.After(e.At.Add(markLife)) {
				old = append(old, slices.Clone(k))
			}
			return nil
		})
		for _, k := range old {
			if err := tx.Bucket(bucketEnded).Delete(k); err != nil {
				return err
			}
		}
		return tx.Bucket(bucketCollections).ForEachBucket(func(k []byte) error {
			ids = append(ids, string(k))
			return nil
		})
	})
	for _, id := range ids {
		err = errors.Join(err, s.sweep(id, now))
	}
	return err
}

func (s *Store) sweep(id string, now time.Time) error {
	return s.db.Update(func(tx *bolt.Tx) error {
		b := tx.Bucket(bucketCollections).Bucket([]byte(id))
		if b == nil {
			return nil
		}
		var m meta
		if !get(b, string(keyMeta), &m) {
			return errDamaged
		}
		if now.After(m.Opened.Add(unusedLife)) {
			return errors.Join(cancelInvites(tx, b), tx.Bucket(bucketCollections).DeleteBucket([]byte(id)))
		}
		maps.DeleteFunc(m.Gone, func(_ string, p person) bool { return now.After(p.At.Add(markLife)) })
		var old []string
		_ = b.Bucket(bucketOpen).ForEach(func(k, v []byte) error {
			var i invite
			if json.Unmarshal(v, &i) != nil || now.After(i.Expires) {
				old = append(old, string(k))
			}
			return nil
		})
		for _, k := range old {
			if err := cancelInvite(tx, b, k); err != nil {
				return err
			}
		}
		if err := m.forgetMarks(b, func(at time.Time) bool { return now.After(at.Add(markLife)) }); err != nil {
			return err
		}
		return put(b, string(keyMeta), m)
	})
}

// forgetMarks deletes removal marks, oldest first, for as long as isOld says so.
func (m *meta) forgetMarks(b *bolt.Bucket, isOld func(time.Time) bool) error {
	if m.Marks == 0 {
		return nil
	}
	var old []stored
	order, records := b.Bucket(bucketOrder).Cursor(), b.Bucket(bucketRecords)
	for k, slot := order.First(); k != nil; k, slot = order.Next() {
		var r stored
		if !hasPrefix(slot, "removed/") || !get(records, string(slot), &r) {
			continue
		}
		if !isOld(r.At) {
			break
		}
		old = append(old, r)
	}
	for _, r := range old {
		if err := m.take(b, r.Record.slot()); err != nil {
			return err
		}
		m.Swept = max(m.Swept, r.Number)
	}
	return nil
}
