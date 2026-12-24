package shared

import (
	"bytes"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sync"
	"testing"
	"time"

	bolt "go.etcd.io/bbolt"
)

func id(name string) string {
	sum := sha256.Sum256([]byte(name))
	return encode(sum[:16])
}

func token(name string) string {
	sum := sha256.Sum256([]byte("token of " + name))
	return encode(sum[:])
}

func sealed(size int) string { return base64.StdEncoding.EncodeToString(make([]byte, size)) }

func as(name string) Who { return Who{Collection: id("dinners"), Token: token(name)} }

type clock struct {
	mu  sync.Mutex
	now time.Time
}

func (c *clock) read() time.Time {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.now
}

func (c *clock) wait(d time.Duration) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.now = c.now.Add(d)
}

const day = 24 * time.Hour

func open(t *testing.T, path, restored string, c *clock) *Store {
	t.Helper()
	s, err := Open(path, restored)
	if err != nil {
		t.Fatal(err)
	}
	s.Now = c.read
	t.Cleanup(func() { s.Close() })
	return s
}

// start gives a store with "dinners" in it, which belongs to ana.
func start(t *testing.T, people ...string) (*Store, *clock, string) {
	t.Helper()
	c, path := &clock{now: time.Date(2026, 12, 22, 12, 0, 0, 0, time.UTC)}, filepath.Join(t.TempDir(), "shared.db")
	s := open(t, path, "", c)
	ok(t, s.Create(as("ana"), id("ana")))
	for _, name := range people {
		ok(t, join(s, name))
	}
	return s, c, path
}

func newInvite(name string) Invite {
	return Invite{ID: id("invite " + name), JoinHash: encode(hash(token("invite " + name))), Greeting: sealed(1053), Welcome: sealed(1053), KeyNumber: 1}
}

func join(s *Store, name string) error {
	if _, err := s.AddInvite(as("ana"), newInvite(name)); err != nil {
		return err
	}
	return accept(s, name, name)
}

func accept(s *Store, invite, name string) error {
	_, err := s.Join(id("invite "+invite), token("invite "+invite), id(name), token(name))
	return err
}

func ok(t *testing.T, err error) {
	t.Helper()
	if err != nil {
		t.Fatal(err)
	}
}

func fails(t *testing.T, err, want error) {
	t.Helper()
	if !errors.Is(err, want) {
		t.Fatalf("got %v, want %v", err, want)
	}
}

func raw(kind, subject, author, phone string, count int64, size int) json.RawMessage {
	b, _ := json.Marshal(Record{format, kind, id(subject), id(author), 1, id(phone), count, sealed(size)})
	return b
}

func write(t *testing.T, s *Store, who string, records ...json.RawMessage) Result {
	t.Helper()
	r, err := s.Write(as(who), records)
	ok(t, err)
	return r
}

func fetch(t *testing.T, s *Store, who string, after int64) *Page {
	t.Helper()
	p, err := s.Changes(as(who), Position{After: after})
	ok(t, err)
	return p
}

func fetchFails(t *testing.T, s *Store, who string, want error) {
	t.Helper()
	_, err := s.Changes(as(who), Position{})
	fails(t, err, want)
}

func TestFullCollection(t *testing.T) {
	t.Parallel()
	s, _, _ := start(t, "ben")
	var count int64
	send := func(kind, subject string) string {
		count++
		return write(t, s, "ana", raw(kind, subject, "ana", "a1", count, 1052)).Refused
	}
	for n := range maxSaves {
		if got := send("save", fmt.Sprint(n)); got != "" {
			t.Fatal(n, got)
		}
	}
	if got := send("save", "one more"); got != "full" {
		t.Errorf("save 201: %q", got)
	}
	if got := send("save", "7"); got != "" {
		t.Errorf("a new version of save 7: %q", got)
	}
	if send("removed", "7") != "" || send("save", "one more") != "" || send("save", "two more") != "full" {
		t.Error("removing one makes room for exactly one")
	}
	for n := range maxDone {
		if got := send("done", fmt.Sprint("d", n)); got != "" {
			t.Fatal(n, got)
		}
	}
	if send("done", "one more") != "full" || send("done", "d7") != "" {
		t.Error("done limit")
	}
	// A phone that reinstalls for ever.
	for n := 1; n < maxPhones; n++ {
		if r := write(t, s, "ana", raw("done", "d1", "ana", fmt.Sprint("phone", n), 1, 1052)); r.Refused != "" {
			t.Fatal(n, r)
		}
	}
	if r := write(t, s, "ana", raw("done", "d1", "ana", "phone too many", 1, 1052)); r.Refused != "full" {
		t.Errorf("%+v", r)
	}
	if r := write(t, s, "ben", raw("done", "d1", "ben", "b1", 1, 1052)); r.Refused != "" {
		t.Errorf("ben pays for ana: %+v", r)
	}
	for n := range MaxMembers - 2 {
		ok(t, join(s, fmt.Sprint("friend", n)))
	}
	fails(t, join(s, "seventh"), ErrFull)
}

// With no end to removals, the oldest marks go, and phones that hadn't heard of those get a full copy.
func TestManyRemovals(t *testing.T) {
	t.Parallel()
	s, _, _ := start(t)
	var count int64
	for range maxMarks/200 + 1 {
		var batch []json.RawMessage
		for range 200 {
			count++
			batch = append(batch, raw("removed", fmt.Sprint(count), "ana", "a1", count, 1052))
		}
		if r := write(t, s, "ana", batch...); r.Accepted != 200 {
			t.Fatalf("%+v", r)
		}
	}
	total, isFull := 0, false
	for after, more, forgotten := int64(1), true, int64(0); more; {
		p, err := s.Changes(as("ana"), Position{After: after, Forgotten: forgotten})
		ok(t, err)
		forgotten = p.Forgotten
		isFull = isFull || p.IsFull
		if total += len(p.Changes); total > maxMarks {
			t.Fatal("goes on for ever")
		}
		after, more = p.Last, p.HasMore
	}
	if !isFull || total < maxMarks/2 {
		t.Errorf("full %v, %d marks", isFull, total)
	}
}

func TestSweep(t *testing.T) {
	t.Parallel()
	s, c, path := start(t, "ben", "cara")
	s.PageRecords = 2
	_, err := s.AddInvite(as("ana"), newInvite("old"))
	ok(t, err)
	write(t, s, "ana", raw("save", "s1", "ana", "a1", 1, 1052), raw("save", "s2", "ana", "a1", 2, 1052), raw("save", "s3", "ana", "a1", 3, 1052),
		raw("save", "s4", "ana", "a1", 4, 1052), raw("removed", "s1", "ana", "a1", 5, 1052))
	ok(t, s.Leave(as("cara")))
	c.wait(8 * day)
	ok(t, s.Sweep())
	ok(t, s.db.View(func(tx *bolt.Tx) error {
		if n := tx.Bucket(bucketInvites).Stats().KeyN; n != 0 {
			t.Errorf("%d invites left", n)
		}
		return nil
	}))
	write(t, s, "ana", raw("save", "s5", "ana", "a1", 6, 1052))
	c.wait(170 * day)
	ok(t, s.Sweep())
	if p := fetch(t, s, "ben", 4); p.IsFull || p.Changes[0].Record.Kind != "removed" {
		t.Errorf("forgot too early: %+v", p)
	}
	fetchFails(t, s, "cara", ErrLeft)
	c.wait(3 * day)
	ok(t, s.Sweep())
	fetchFails(t, s, "cara", ErrNotFound)

	// Ben's phone never heard that s1 was removed. It gets everything, once, over several replies.
	p := fetch(t, s, "ben", 4)
	if !p.IsFull || p.After != 0 || !p.HasMore {
		t.Fatalf("%+v", p)
	}
	// His tablet stopped at a number that his phone passes on the way.
	if !fetch(t, s, "ben", p.Last).IsFull {
		t.Error("the tablet misses the removal")
	}
	saves := len(p.Changes)
	for p.HasMore {
		p, err = s.Changes(as("ben"), Position{After: p.Last, Forgotten: p.Forgotten})
		if ok(t, err); p.IsFull {
			t.Fatal("began again")
		}
		saves += len(p.Changes)
	}
	if saves != 4 {
		t.Errorf("%d saves", saves)
	}
	if fetch(t, s, "ben", p.Last).IsFull || fetch(t, s, "ben", 0).IsFull {
		t.Error("up to date, or new, and still a full copy")
	}

	// Looking counts as use, so a collection people only read stays.
	c.wait(300 * day)
	fetch(t, s, "ben", 0)
	c.wait(300 * day)
	ok(t, s.Sweep())
	fetch(t, s, "ben", 0)
	c.wait(366 * day)
	ok(t, s.Sweep())
	fetchFails(t, s, "ben", ErrNotFound)

	ok(t, s.Create(as("ana"), id("ana")))
	ok(t, s.End(as("ana")))
	fetchFails(t, s, "ana", ErrEnded)
	c.wait(181 * day)
	fetchFails(t, s, "ana", ErrNotFound)
	ok(t, s.Sweep())
	ok(t, s.Close())
	db, err := bolt.Open(path, 0o600, nil)
	ok(t, err)
	defer db.Close()
	ok(t, db.View(func(tx *bolt.Tx) error {
		for _, name := range [][]byte{bucketCollections, bucketInvites, bucketEnded} {
			if k, _ := tx.Bucket(name).Cursor().First(); k != nil {
				t.Errorf("%s has something left", name)
			}
		}
		return nil
	}))
}

func TestNoRoomForNewCollections(t *testing.T) {
	t.Parallel()
	s, _, _ := start(t)
	for n := range int64(100) {
		write(t, s, "ana", raw("save", fmt.Sprint(n), "ana", "a1", n+1, maxRecord+overhead))
	}
	s.MaxFile = 1 << 20
	other := Who{Collection: id("other"), Token: token("ben")}
	fails(t, s.Create(other, id("ben")), ErrNoRoom)
	ok(t, s.Create(as("ana"), id("ana"))) // asking again about one that's here
	write(t, s, "ana", raw("save", "more", "ana", "a1", 101, 1052))
	ok(t, join(s, "cara"))
	// Past the second limit nothing is added either, but everyone can still get out.
	s.MaxTotal = 1 << 20
	if r := write(t, s, "ana", raw("removed", "0", "ana", "a1", 102, 1052), raw("save", "too much", "ana", "a1", 103, 1052), raw("removed", "1", "ana", "a1", 104, 1052)); r.Accepted != 1 || r.Refused != "full" {
		t.Errorf("%+v", r)
	}
	for _, more := range []json.RawMessage{raw("save", "too much", "ana", "a1", 103, 1052), raw("save", "2", "ana", "a1", 103, 1052), raw("done", "2", "ana", "a1", 103, 1052)} {
		if r := write(t, s, "ana", more); r.Accepted != 0 || r.Refused != "full" {
			t.Errorf("%+v", r)
		}
	}
	// The phone sets the refused one aside, so the removal behind it gets through.
	if r := write(t, s, "ana", raw("removed", "1", "ana", "a1", 104, 1052)); r.Accepted != 1 {
		t.Errorf("%+v", r)
	}
	_, err := s.Write(as("ana"), []json.RawMessage{raw("removed", "never there", "ana", "a1", 105, 1052)})
	fails(t, err, ErrNoRoom)
	if r := write(t, s, "ana", raw("save", "more", "ana", "a1", 101, 1052)); r.Accepted != 1 {
		t.Errorf("a repeat adds nothing: %+v", r)
	}
	fails(t, join(s, "dan"), ErrNoRoom)
	ok(t, s.ChangeKeys(as("ana"), KeyChange{KeyNumber: 2, Position: fetch(t, s, "ana", 0).last(t, s), Messages: map[string]string{id("ana"): sealed(1073), id("cara"): sealed(1073)}}))
	ok(t, s.Leave(as("cara")))
	// Erasing makes room, though the file stays as big as it was.
	ok(t, s.End(as("ana")))
	ok(t, s.Create(other, id("ben")))
}

// last is the number of the newest change.
func (p *Page) last(t *testing.T, s *Store) int64 {
	for p.HasMore {
		p = fetch(t, s, "ana", p.Last)
	}
	return p.Last
}

// Many collections, started before there was no more room.
func TestTheFileStopsGrowing(t *testing.T) {
	t.Parallel()
	s, _, path := start(t)
	s.MaxTotal = 8 << 20
	stopped := 0
	for n := range 6 {
		who := Who{Collection: id(fmt.Sprint("c", n)), Token: token("ana")}
		ok(t, s.Create(who, id("ana")))
		for k := range int64(60) {
			var batch []json.RawMessage
			for i := range int64(3) {
				batch = append(batch, raw("save", fmt.Sprint(k, i), "ana", "a1", k*3+i+1, maxRecord+overhead))
			}
			r, err := s.Write(who, batch)
			ok(t, err)
			if r.Refused == "full" {
				stopped++
				break
			}
		}
	}
	info, err := os.Stat(path)
	ok(t, err)
	if stopped == 0 || info.Size() > 2*s.MaxTotal || s.Used() > s.MaxTotal+1<<20 {
		t.Errorf("stopped %d times, file %d, used %d", stopped, info.Size(), s.Used())
	}
}

func TestRunChangesOnlyAfterARestore(t *testing.T) {
	t.Parallel()
	s, c, path := start(t)
	run, backup := s.run, path+".backup"
	ok(t, s.Backup(backup))
	ok(t, s.Backup(backup)) // over the last one
	if info, err := os.Stat(backup); err != nil || info.Mode().Perm() != 0o600 {
		t.Errorf("%v, %v", info, err)
	}
	if left, _ := filepath.Glob(path + "*.part"); len(left) != 0 {
		t.Error(left)
	}
	write(t, s, "ana", raw("save", "s1", "ana", "a1", 1, 1052)) // still works
	ok(t, s.Close())
	reopen := func(path, restored string) string {
		s := open(t, path, restored, c)
		defer s.Close()
		return s.run
	}
	if reopen(path, "") != run {
		t.Error("a restart isn't a restore")
	}
	restored := reopen(backup, "")
	if restored == run || reopen(backup, "") != restored {
		t.Error("a backup starts one new run")
	}
	// A disk snapshot can't know that it's one, so whoever restores it has to say so.
	snapshot := reopen(path, "2026-12-22")
	if snapshot == run || reopen(path, "2026-12-22") != snapshot || reopen(path, "") != snapshot || reopen(path, "2026-12-23") == snapshot {
		t.Error("a new label starts one new run")
	}
}

func TestInvitesFromBeforeARestoreAreClosed(t *testing.T) {
	t.Parallel()
	s, c, path := start(t)
	for _, name := range []string{"used", "cancelled"} {
		_, err := s.AddInvite(as("ana"), newInvite(name))
		ok(t, err)
	}
	ok(t, s.Backup(path+".backup"))
	ok(t, accept(s, "used", "ben"))
	ok(t, s.CancelInvite(as("ana"), id("invite cancelled")))
	ok(t, s.Close())

	s = open(t, path+".backup", "", c)
	fails(t, join(s, "dan"), ErrWaiting)
	for _, confirm := range []bool{false, true} {
		if confirm {
			ok(t, s.Confirm(as("ana"), 1))
		}
		fails(t, accept(s, "used", "cara"), ErrNotFound)
		fails(t, accept(s, "cancelled", "cara"), ErrNotFound)
	}
	fails(t, join(s, "cara"), ErrOldKey)
	ok(t, newKeys(s, 2, nil, "ana"))
	_, err := s.AddInvite(as("ana"), withKey(newInvite("cara"), 2))
	ok(t, err)
	ok(t, accept(s, "cara", "cara"))
}

func withKey(in Invite, number int64) Invite {
	in.KeyNumber = number
	return in
}

func newKeys(s *Store, number int64, removes []string, stays ...string) error {
	c := KeyChange{KeyNumber: number, Messages: map[string]string{}}
	for _, name := range stays {
		c.Messages[id(name)] = sealed(1073)
	}
	for _, name := range removes {
		c.Remove = append(c.Remove, id(name))
	}
	return s.ChangeKeys(as("ana"), c)
}

// The owner's phone may never have seen whoever left.
func TestNewKeysAreAskedForUntilTheyCome(t *testing.T) {
	t.Parallel()
	s, c, path := start(t, "ben", "eve", "dan")
	needsKeys := func(want bool) {
		t.Helper()
		if got := fetch(t, s, "ana", 0).NeedsKeys; got != want {
			t.Fatalf("got %v, want %v", got, want)
		}
		if fetch(t, s, "ben", 0).NeedsKeys {
			t.Fatal("only the owner can do something about it")
		}
	}
	needsKeys(false)
	_, err := s.AddInvite(as("ana"), newInvite("open"))
	ok(t, err)
	ok(t, s.Leave(as("eve")))
	needsKeys(true)

	// Eve has the keys that an invite would give. Dan may not have had his answer yet.
	fails(t, accept(s, "open", "fay"), ErrNotFound)
	fails(t, join(s, "gus"), ErrOldKey)
	ok(t, accept(s, "dan", "dan"))

	ok(t, s.Close())
	s = open(t, path, "", c)
	needsKeys(true)
	fails(t, newKeys(s, 2, nil, "ana", "ben"), ErrChanged)
	needsKeys(true)
	ok(t, newKeys(s, 2, nil, "ana", "ben", "dan"))
	needsKeys(false)

	ok(t, s.Remove(as("ana"), id("eve"))) // gone already
	needsKeys(false)
	ok(t, s.Remove(as("ana"), id("dan")))
	needsKeys(true)
	ok(t, newKeys(s, 3, nil, "ana", "ben"))
	needsKeys(false)

	// Someone may have joined after the backup and gone again. Repeated keys aren't new.
	ok(t, s.Backup(path+".backup"))
	ok(t, s.Close())
	s = open(t, path+".backup", "", c)
	needsKeys(false)
	ok(t, s.Confirm(as("ana"), 3))
	needsKeys(true)
	ok(t, s.ChangeKeys(as("ana"), KeyChange{KeyNumber: 4, IsRepeat: true, Messages: map[string]string{id("ana"): sealed(1073), id("ben"): sealed(1073)}}))
	needsKeys(true)
	ok(t, newKeys(s, 5, nil, "ana", "ben"))
	needsKeys(false)
}

func TestBackupWhileWriting(t *testing.T) {
	t.Parallel()
	s, c, path := start(t)
	var wg sync.WaitGroup
	stop := make(chan struct{})
	wg.Go(func() {
		for n := int64(1); ; n++ { // for as long as the backups take
			select {
			case <-stop:
				return
			default:
			}
			if _, err := s.Write(as("ana"), []json.RawMessage{raw("save", fmt.Sprint(n%150), "ana", "a1", n, 1052)}); err != nil {
				t.Error(err)
				return
			}
		}
	})
	defer wg.Wait()
	defer close(stop)
	for n := range 20 {
		copied := fmt.Sprint(path, n)
		ok(t, os.WriteFile(copied+".plain", []byte("left over"), 0o600))
		ok(t, s.Backup(copied))
		for _, end := range []string{".plain", ".part"} {
			if _, err := os.Stat(copied + end); !errors.Is(err, os.ErrNotExist) {
				t.Errorf("%s is still there", end)
			}
		}
		b := open(t, copied, "", c)
		b.PageRecords = 1_000
		p := fetch(t, b, "ana", 0)
		if p.HasMore || (len(p.Changes) > 0 && p.Changes[len(p.Changes)-1].Number != p.Last) {
			t.Errorf("%d changes up to %d", len(p.Changes), p.Last)
		}
	}
}

func TestBackupLeavesOutWhatWasErased(t *testing.T) {
	t.Parallel()
	s, c, path := start(t)
	secret := bytes.Repeat([]byte("erased"), 200)[:1052]
	r, _ := json.Marshal(Record{format, "save", id("s1"), id("ana"), 1, id("a1"), 1, base64.StdEncoding.EncodeToString(secret)})
	write(t, s, "ana", r, raw("save", "s2", "ana", "a1", 2, 1052))
	has := func() bool {
		ok(t, s.Backup(path+".backup"))
		file, err := os.ReadFile(path + ".backup")
		ok(t, err)
		return bytes.Contains(file, []byte(base64.StdEncoding.EncodeToString(secret)))
	}
	if !has() {
		t.Error("looked for the wrong thing")
	}
	write(t, s, "ana", raw("removed", "s1", "ana", "a1", 3, 1052))
	if has() {
		t.Error("the backup still has it")
	}
	if p := fetch(t, open(t, path+".backup", "", c), "ana", 0); len(p.Changes) != 2 {
		t.Errorf("%+v", p)
	}
}

// These are worth a backup at once.
func TestImportantChanges(t *testing.T) {
	t.Parallel()
	s, _, _ := start(t, "ben", "cara", "dan")
	write(t, s, "ana", raw("save", "s1", "ana", "a1", 1, 1052))
	fails(t, s.ChangeKeys(as("ana"), KeyChange{KeyNumber: 1, Messages: map[string]string{id("ana"): sealed(1073)}}), ErrOldKey)
	select {
	case <-s.Important:
		t.Fatal("nothing happened yet")
	default:
	}
	for what, work := range map[string]func() error{
		"leave":  func() error { return s.Leave(as("ben")) },
		"remove": func() error { return s.Remove(as("ana"), id("cara")) },
	} {
		ok(t, work())
		select {
		case <-s.Important:
		default:
			t.Error(what)
		}
	}
	ok(t, s.ChangeKeys(as("ana"), KeyChange{KeyNumber: 2, Position: 1, Remove: []string{id("dan")}, Messages: map[string]string{id("ana"): sealed(1073)}}))
	ok(t, s.End(as("ana"))) // doesn't block on a full channel
	<-s.Important
}
