package api

import (
	"bytes"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"log/slog"
	"maps"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"reflect"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/daedal00/share_me/server/internal/shared"
	"github.com/daedal00/share_me/server/internal/store"
)

// fixtures are read by the app's tests too, against the pretend server its merge tests use.
type fixtures struct {
	PageSize  int
	IDs       map[string]string
	Good, Bad []json.RawMessage
	Page      map[string]any
	Stories   []struct {
		Name  string
		Steps []step
	}
}

type step struct {
	Do, Who, Person  string
	Records          []string
	Status           int
	Accepted         int
	Refused          bool
	Number           int64
	After, KeyNumber int64
	IsWaiting        bool
	IsRepeat         bool
	Last             *int64
	HasMore          bool
	Changes          []string
	Members          []string
	ServerKey        int64
	HasKeys, NewRun  bool
	Position         int64
	Stays, Removes   []string
}

func loadFixtures(t *testing.T) (f fixtures) {
	t.Helper()
	raw, err := os.ReadFile("../../../ShareMeKit/Tests/shared-server.json")
	if err != nil {
		t.Fatal(err)
	}
	if err := json.Unmarshal(raw, &f); err != nil {
		t.Fatal(err)
	}
	return f
}

func id(name string) string {
	sum := sha256.Sum256([]byte(name))
	return base64.RawURLEncoding.EncodeToString(sum[:16])
}

func token(name string) string {
	sum := sha256.Sum256([]byte("token of " + name))
	return base64.RawURLEncoding.EncodeToString(sum[:])
}

func hashed(text string) string {
	sum := sha256.Sum256([]byte(text))
	return base64.RawURLEncoding.EncodeToString(sum[:])
}

func sealed(size int) string { return base64.StdEncoding.EncodeToString(make([]byte, size)) }

// world is a server with one collection in it, "dinners", which belongs to ana.
type world struct {
	*testing.T
	server *Server
	path   string
	log    *syncBuffer
	mu     sync.Mutex
	now    time.Time
}

type syncBuffer struct {
	mu sync.Mutex
	bytes.Buffer
}

func (b *syncBuffer) Write(p []byte) (int, error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.Buffer.Write(p)
}

func newWorld(t *testing.T, people ...string) *world {
	t.Helper()
	w := &world{T: t, path: filepath.Join(t.TempDir(), "shared.db"), log: &syncBuffer{}, now: time.Date(2026, 12, 22, 12, 0, 0, 0, time.UTC)}
	w.server = &Server{Verifier: fakeVerifier{}, Logger: slog.New(slog.NewJSONHandler(w.log, nil)), Now: w.clock}
	w.open(w.path)
	t.Cleanup(func() { w.server.Shared.Close() })
	w.want(204, w.create("dinners", "ana", "app-ana"))
	for _, name := range people {
		w.join(name)
	}
	return w
}

func (w *world) clock() time.Time {
	w.mu.Lock()
	defer w.mu.Unlock()
	return w.now
}

func (w *world) wait(d time.Duration) {
	w.mu.Lock()
	defer w.mu.Unlock()
	w.now = w.now.Add(d)
}

func (w *world) open(path string) {
	w.Helper()
	db, err := shared.Open(path, "")
	if err != nil {
		w.Fatal(err)
	}
	db.Now = w.clock
	w.server.Shared = db
}

func (w *world) call(method, path, auth string, body any, headers ...string) *httptest.ResponseRecorder {
	raw, ok := body.(string)
	if !ok {
		b, err := json.Marshal(body)
		if err != nil {
			w.Fatal(err)
		}
		raw = string(b)
	}
	r := httptest.NewRequest(method, path, strings.NewReader(raw))
	if auth != "" {
		r.Header.Set("Authorization", "Bearer "+auth)
	}
	for i := 0; i < len(headers); i += 2 {
		r.Header.Set(headers[i], headers[i+1])
	}
	rec := httptest.NewRecorder()
	w.server.Handler().ServeHTTP(rec, r)
	return rec
}

func (w *world) want(status int, got *httptest.ResponseRecorder, code ...string) {
	w.Helper()
	if got.Code != status || (len(code) > 0 && !strings.Contains(got.Body.String(), `"code":"`+code[0]+`"`)) {
		w.Fatalf("got %d %.300s, want %d %v", got.Code, got.Body, status, code)
	}
}

func (w *world) create(collection, owner, proof string) *httptest.ResponseRecorder {
	return w.call("POST", "/v1/shared", "", map[string]string{"id": id(collection), "member": id(owner), "token": token(owner)}, "X-App-Transaction", proof)
}

func (w *world) invite(who, name string, key int64) *httptest.ResponseRecorder {
	return w.call("POST", "/v1/shared/"+id("dinners")+"/invites", token(who), shared.Invite{ID: id("invite " + name), JoinHash: hashed(token("invite " + name)),
		Greeting: sealed(1053), Welcome: sealed(2077), KeyNumber: key})
}

func (w *world) accept(invite, name string) *httptest.ResponseRecorder {
	return w.call("POST", "/v1/join/"+id("invite "+invite)+"/accept", "",
		map[string]string{"joinToken": token("invite " + invite), "member": id(name), "token": token(name)}, "X-App-Transaction", "app-"+name)
}

func (w *world) look(name, joinToken, proof string) *httptest.ResponseRecorder {
	return w.call("POST", "/v1/join/"+id("invite "+name), "", map[string]string{"joinToken": joinToken}, "X-App-Transaction", proof)
}

func (w *world) join(name string) {
	w.Helper()
	w.want(200, w.invite("ana", name, 1))
	w.want(200, w.accept(name, name))
}

// record reads "kind subject author phone key count".
func record(text string) shared.Record {
	r := shared.Record{Format: 1, Sealed: sealed(1052)}
	if _, err := fmt.Sscan(text, &r.Kind, &r.Subject, &r.Author, &r.Installation, &r.KeyNumber, &r.Count); err != nil {
		panic(err)
	}
	r.Subject, r.Author, r.Installation = id(r.Subject), id(r.Author), id(r.Installation)
	return r
}

func (w *world) send(who string, records ...string) *httptest.ResponseRecorder {
	all := []shared.Record{}
	for _, text := range records {
		all = append(all, record(text))
	}
	return w.sendAll(who, all)
}

func (w *world) sendAll(who string, records any) *httptest.ResponseRecorder {
	return w.call("POST", "/v1/shared/"+id("dinners")+"/changes", token(who), map[string]any{"changes": records})
}

func (w *world) fetch(who string, after int64) *httptest.ResponseRecorder {
	return w.call("GET", fmt.Sprintf("/v1/shared/%s/changes?after=%d", id("dinners"), after), token(who), "")
}

func (w *world) keys(who string, number, position int64, stays, removes []string, isRepeat ...bool) *httptest.ResponseRecorder {
	c := shared.KeyChange{KeyNumber: number, Position: position, Messages: map[string]string{}, IsRepeat: slices.Contains(isRepeat, true)}
	for _, name := range stays {
		c.Messages[id(name)] = base64.StdEncoding.EncodeToString(append([]byte{1}, make([]byte, 1072)...))
	}
	for _, name := range removes {
		c.Remove = append(c.Remove, id(name))
	}
	return w.call("POST", "/v1/shared/"+id("dinners")+"/keys", token(who), c)
}

func (w *world) page(who string, after int64) (p shared.Page) {
	w.Helper()
	r := w.fetch(who, after)
	w.want(200, r)
	if err := json.Unmarshal(r.Body.Bytes(), &p); err != nil {
		w.Fatal(err)
	}
	return p
}

func (w *world) result(r *httptest.ResponseRecorder) (out shared.Result) {
	w.Helper()
	w.want(200, r)
	if err := json.Unmarshal(r.Body.Bytes(), &out); err != nil {
		w.Fatal(err)
	}
	return out
}

func (w *world) about(who, person, what string) *httptest.ResponseRecorder {
	return w.call("POST", "/v1/shared/"+id("dinners")+"/members/"+id(person)+"/"+what, token(who), "")
}

func (w *world) restore() {
	w.Helper()
	_ = w.server.Shared.Close()
	w.open(w.path + ".backup")
}

func TestSharedStories(t *testing.T) {
	t.Parallel()
	f := loadFixtures(t)
	for name, want := range f.IDs {
		if id(name) != want {
			t.Fatalf("ID of %s", name)
		}
	}
	for _, story := range f.Stories {
		t.Run(story.Name, func(t *testing.T) {
			t.Parallel()
			w := newWorld(t)
			w.server.Shared.PageRecords = f.PageSize
			run := w.page("ana", 0).Run
			for n, s := range story.Steps {
				at := fmt.Sprintf("step %d, %s %s", n+1, s.Who, s.Do)
				status := func(r *httptest.ResponseRecorder) {
					t.Helper()
					if want := s.Status; r.Code != want && !(want == 200 && r.Code == 204) {
						t.Fatalf("%s: %d %s, want %d", at, r.Code, r.Body, want)
					}
				}
				switch s.Do {
				case "join":
					w.join(s.Who)
				case "leave":
					w.want(204, w.call("POST", "/v1/shared/"+id("dinners")+"/leave", token(s.Who), ""))
				case "backup":
					if err := w.server.Shared.Backup(w.path + ".backup"); err != nil {
						t.Fatal(err)
					}
				case "restore":
					w.restore()
					w.server.Shared.PageRecords = f.PageSize
				case "keys":
					status(w.keys(s.Who, s.KeyNumber, s.Position, s.Stays, s.Removes, s.IsRepeat))
				case "confirm":
					status(w.call("POST", "/v1/shared/"+id("dinners")+"/confirm", token(s.Who), map[string]int64{"keyNumber": s.KeyNumber}))
				case "pause":
					status(w.about(s.Who, s.Person, "pause"))
				case "send":
					r := w.send(s.Who, s.Records...)
					status(r)
					if s.Status == 200 {
						if got := w.result(r); got.Accepted != s.Accepted || (got.Refused != "") != s.Refused || got.Number != s.Number {
							t.Fatalf("%s: %+v", at, got)
						}
					}
				case "fetch":
					r := w.fetch(s.Who, s.After)
					status(r)
					if s.Status != 200 {
						continue
					}
					p := w.page(s.Who, s.After)
					var changes, members []string
					for _, c := range p.Changes {
						changes = append(changes, fmt.Sprint(c.Number, " ", c.Record.Kind, " ", nameOf(f.IDs, c.Record.Subject)))
					}
					for _, m := range p.Members {
						members = append(members, nameOf(f.IDs, m))
					}
					slices.Sort(members)
					if p.Last != *s.Last || p.HasMore != s.HasMore || !slices.Equal(changes, s.Changes) || (p.Run != run) != s.NewRun || p.IsFull || p.IsWaiting != s.IsWaiting ||
						(s.Members != nil && !slices.Equal(members, s.Members)) || (s.ServerKey != 0 && p.KeyNumber != s.ServerKey) || (s.HasKeys && p.Keys == "") {
						t.Fatalf("%s: %+v %v", at, p, members)
					}
				default:
					t.Fatal(s.Do)
				}
			}
		})
	}
}

func nameOf(ids map[string]string, id string) string {
	for name, known := range ids {
		if known == id {
			return name
		}
	}
	return "?"
}

func TestSharedRecordFormat(t *testing.T) {
	t.Parallel()
	f := loadFixtures(t)
	w := newWorld(t)
	send := func(raw json.RawMessage) *httptest.ResponseRecorder {
		w.wait(time.Minute)
		return w.sendAll("ana", []json.RawMessage{raw})
	}
	// The good ones come from the app. They have another key or authors who aren't here, and get as far as that.
	for _, raw := range f.Good {
		if got := send(raw).Body.String(); !strings.Contains(got, "old_key") && !strings.Contains(got, "not_allowed") {
			t.Errorf("%s for %.120s", got, raw)
		}
	}
	for _, raw := range f.Bad {
		var bad struct {
			Why    string
			Record json.RawMessage
		}
		_ = json.Unmarshal(raw, &bad)
		if got := w.result(send(bad.Record)); got.Refused != "bad_record" {
			t.Errorf("%s: %+v", bad.Why, got)
		}
	}
	biggest := record("save s1 ana a1 1 1")
	biggest.Sealed = sealed(16_412)
	if got := w.result(w.sendAll("ana", []shared.Record{biggest})); got.Accepted != 1 {
		t.Errorf("biggest: %+v", got)
	}
}

// The app's tests read the same reply.
func TestSharedPageFormat(t *testing.T) {
	t.Parallel()
	f := loadFixtures(t)
	w := newWorld(t, "ben")
	w.result(w.send("ana", "save s1 ana a1 1 1", "save s2 ana a1 1 2"))
	w.want(204, w.keys("ana", 2, 2, []string{"ana", "ben"}, nil))
	var got map[string]any
	_ = json.Unmarshal(w.fetch("ben", 0).Body.Bytes(), &got)
	if run, _ := got["run"].(string); len(run) != 22 {
		t.Errorf("run %q", run)
	}
	got["run"] = "RUN"
	if !reflect.DeepEqual(got, f.Page) {
		t.Errorf("got %v\nwant %v", got, f.Page)
	}
}

func TestSharedIsOffByDefault(t *testing.T) {
	t.Parallel()
	w := newWorld(t)
	db := w.server.Shared
	w.server.Shared = nil
	defer func() { w.server.Shared = db }()
	w.want(404, w.create("other", "ben", "app-ben"))
	w.want(404, w.fetch("ana", 0))
	w.want(404, w.invite("ana", "x", 1))
	w.want(404, w.look("x", token("invite x"), "app-ben"))
}

// Someone who guesses must learn nothing from the answer.
func TestSharedGivesStrangersOneAnswer(t *testing.T) {
	t.Parallel()
	w := newWorld(t, "ben")
	w.want(200, w.invite("ana", "open", 1))
	path := "/v1/shared/" + id("dinners") + "/changes?after=0"
	first := w.call("GET", path, token("stranger"), "")
	w.want(404, first, "not_found")
	for _, r := range []*httptest.ResponseRecorder{
		w.call("GET", path, "", ""),
		w.call("GET", path, "short", ""),
		w.call("GET", path, token("ana")+"=", ""),
		w.call("GET", strings.Replace(path, id("dinners"), id("nothing"), 1), token("ana"), ""),
		w.call("GET", strings.Replace(path, id("dinners"), "x", 1), token("ana"), ""),
		w.call("DELETE", "/v1/shared/"+id("dinners"), token("stranger"), ""),
		w.call("DELETE", "/v1/shared/"+id("dinners"), token("invite open"), ""),
		w.look("nothing", token("invite open"), "app-1"),
		w.look("open", token("wrong"), "app-1"),
		w.look("open", "", "app-1"),
	} {
		if r.Code != 404 || r.Body.String() != first.Body.String() {
			t.Errorf("%d %s", r.Code, r.Body)
		}
	}
	// Someone removed lately hears so, and after 180 days they're a stranger.
	w.want(204, w.keys("ana", 2, 0, []string{"ana"}, []string{"ben"}))
	w.want(410, w.fetch("ben", 0), "removed")
	w.wait(181 * 24 * time.Hour)
	if r := w.fetch("ben", 0); r.Code != 404 || r.Body.String() != first.Body.String() {
		t.Errorf("long gone: %d %s", r.Code, r.Body)
	}
}

func TestSharedOnlyTheOwnerDecides(t *testing.T) {
	t.Parallel()
	w := newWorld(t, "ben")
	base := "/v1/shared/" + id("dinners")
	w.want(403, w.invite("ben", "x", 1), "not_allowed")
	w.want(403, w.call("DELETE", base+"/invites/"+id("x"), token("ben"), ""), "not_allowed")
	w.want(403, w.keys("ben", 2, 0, []string{"ana", "ben"}, nil), "not_allowed")
	w.want(403, w.call("POST", base+"/keys", token("ben"), strings.Repeat(" ", keysBody+1)), "not_allowed") // before the body is read
	w.want(403, w.call("POST", base+"/confirm", token("ben"), `{"keyNumber":1}`), "not_allowed")
	w.want(403, w.about("ben", "ana", "pause"), "not_allowed")
	w.want(403, w.about("ben", "ana", "remove"), "not_allowed")
	w.want(400, w.about("ana", "ana", "pause"))
	w.want(400, w.about("ana", "ana", "remove"))
	w.want(400, w.about("ana", "nobody", "pause"))
	w.want(403, w.call("DELETE", base, token("ben"), ""), "not_allowed")
	w.want(400, w.call("POST", base+"/leave", token("ana"), "")) // or nobody could remove anyone
	w.want(400, w.keys("ana", 2, 0, []string{"ben"}, []string{"ana"}))
}

func TestSharedInvites(t *testing.T) {
	t.Parallel()
	w := newWorld(t)
	base := "/v1/shared/" + id("dinners") + "/invites"
	w.want(409, w.invite("ana", "ben", 2), "old_key")
	w.want(200, w.invite("ana", "ben", 1))
	w.want(200, w.invite("ana", "ben", 1)) // the reply got lost
	for range 3 {
		r := w.look("ben", token("invite ben"), "app-ben")
		w.want(200, r)
		if body := r.Body.String(); !strings.Contains(body, sealed(1053)) || strings.Contains(body, sealed(2077)) || strings.Contains(body, "welcome") ||
			!strings.Contains(body, `"expires":"2026-12-29T12:00:00Z"`) {
			t.Fatal(body)
		}
	}
	if p := w.page("ana", 0); len(p.Members) != 1 {
		t.Errorf("looking let someone in: %v", p.Members)
	}
	r := w.accept("ben", "ben")
	w.want(200, r)
	if !strings.Contains(r.Body.String(), sealed(2077)) {
		t.Error("no welcome")
	}
	w.want(200, w.accept("ben", "ben")) // the reply got lost
	w.want(410, w.accept("ben", "cara"), "used")
	w.want(410, w.look("ben", token("invite ben"), "app-cara"), "used")
	w.want(409, w.invite("ana", "ben", 1), "taken")

	w.want(200, w.invite("ana", "again", 1))
	w.want(409, w.accept("again", "ben"), "taken")
	w.want(204, w.call("DELETE", base+"/"+id("invite again"), token("ana"), ""))
	w.want(404, w.accept("again", "cara"))

	w.want(200, w.invite("ana", "late", 1))
	w.wait(7*24*time.Hour - time.Second)
	w.want(200, w.look("late", token("invite late"), "app-cara"))
	w.wait(time.Second)
	w.want(404, w.accept("late", "cara"))

	// Five may be open. A key change closes them all, and someone removed can't come back as themselves.
	for n := range 5 {
		w.want(200, w.invite("ana", fmt.Sprint(n), 1))
	}
	w.want(409, w.invite("ana", "sixth", 1), "too_many")
	w.want(204, w.keys("ana", 2, 0, []string{"ana"}, []string{"ben"}))
	for n := range 5 {
		w.want(404, w.accept(fmt.Sprint(n), "cara"))
	}
	w.want(200, w.invite("ana", "sixth", 2))
	w.want(409, w.accept("sixth", "ben"), "taken")
	w.want(409, w.call("POST", "/v1/join/"+id("invite sixth")+"/accept", "", // nor with another token
		map[string]string{"joinToken": token("invite sixth"), "member": id("ben"), "token": token("new")}, "X-App-Transaction", "app-ben"), "taken")
	w.want(200, w.accept("sixth", "cara"))
}

func TestSharedJoinAllAtOnce(t *testing.T) {
	t.Parallel()
	w := newWorld(t)
	w.want(200, w.invite("ana", "one", 1))
	if won := w.race(50, func(n int) int { return w.accept("one", fmt.Sprint("guest", n)).Code }); won[200] != 1 || won[410] != 49 {
		t.Fatalf("%v", won)
	}
	if p := w.page("ana", 0); len(p.Members) != 2 {
		t.Fatalf("%d members", len(p.Members))
	}
	// Five invites and four places.
	for n := range 5 {
		w.want(200, w.invite("ana", fmt.Sprint(n), 1))
	}
	if won := w.race(5, func(n int) int { return w.accept(fmt.Sprint(n), fmt.Sprint("friend", n)).Code }); won[200] != 4 || won[409] != 1 {
		t.Fatalf("%v", won)
	}
}

func (w *world) race(times int, work func(n int) int) map[int]int {
	var wg sync.WaitGroup
	var mu sync.Mutex
	codes, start := map[int]int{}, make(chan struct{})
	for n := range times {
		wg.Go(func() {
			<-start
			code := work(n)
			mu.Lock()
			codes[code]++
			mu.Unlock()
		})
	}
	close(start)
	wg.Wait()
	return codes
}

// Either the new person gets in and the removal has to be done again, or the removal wins and the invite is gone.
func TestSharedJoinWhileKeysChange(t *testing.T) {
	t.Parallel()
	for range 20 {
		w := newWorld(t, "ben")
		w.want(200, w.invite("ana", "cara", 1))
		var joined, changed int
		w.race(2, func(n int) int {
			if n == 0 {
				joined = w.accept("cara", "cara").Code
			} else {
				changed = w.keys("ana", 2, 0, []string{"ana"}, []string{"ben"}).Code
			}
			return 0
		})
		p := w.page("ana", 0)
		switch {
		case joined == 200 && changed == 409 && len(p.Members) == 3 && p.KeyNumber == 1:
		case joined == 404 && changed == 204 && len(p.Members) == 1 && p.KeyNumber == 2:
		default:
			t.Fatalf("joined %d, changed %d, %+v", joined, changed, p)
		}
	}
}

func TestSharedTwoPeopleWriteAtOnce(t *testing.T) {
	t.Parallel()
	w := newWorld(t, "ben")
	w.race(100, func(n int) int {
		who, phone := "ana", fmt.Sprint("a", n)
		if n%2 == 1 {
			who, phone = "ben", fmt.Sprint("b", n)
		}
		r := w.send(who, fmt.Sprintf("save s%d %s %s 1 1", n, who, phone), fmt.Sprintf("done same %s %s 1 2", who, phone))
		if r.Code != 200 {
			t.Errorf("%d %s", r.Code, r.Body)
		}
		return r.Code
	})
	var numbers []int64
	for after, more := int64(0), true; more; {
		p := w.page("ana", after)
		for _, c := range p.Changes {
			numbers = append(numbers, c.Number)
		}
		after, more = p.Last, p.HasMore
	}
	if len(numbers) != 101 || !slices.IsSorted(numbers) || len(slices.Compact(numbers)) != 101 || numbers[100] != 200 {
		t.Errorf("%d changes: %v", len(numbers), numbers)
	}
}

func TestSharedRateLimits(t *testing.T) {
	t.Parallel()
	w := newWorld(t, "ben")
	w.wait(time.Minute)
	for range sharedPerMinute {
		w.want(200, w.fetch("ana", 0))
	}
	r := w.fetch("ana", 0)
	w.want(429, r, "slow_down")
	if r.Header().Get("Retry-After") != "60" {
		t.Error("no Retry-After")
	}
	w.want(200, w.fetch("ben", 0))
	w.wait(time.Minute)
	w.want(200, w.fetch("ana", 0))

	for n := range createsPerDay {
		w.want(204, w.create(fmt.Sprint("c", n), "zoe", "app-zoe"))
	}
	w.want(429, w.create("c9", "zoe", "app-zoe"))
	w.want(204, w.create("c10", "yan", "app-yan"))
	w.want(401, w.create("c11", "yan", ""))

	for range joinsPerDay {
		w.want(404, w.look("x", token("x"), "app-zoe"))
		w.want(404, w.accept("x", "zoe"))
	}
	w.want(429, w.look("x", token("x"), "app-zoe"))
	w.want(429, w.accept("x", "zoe"))
	w.want(401, w.look("x", token("x"), ""))
	w.wait(24 * time.Hour)
	w.want(404, w.accept("x", "zoe"))
}

func TestSharedHostileRequests(t *testing.T) {
	t.Parallel()
	w := newWorld(t)
	base := "/v1/shared/" + id("dinners")
	big := strings.Repeat(" ", sharedBody+1)
	w.want(413, w.call("POST", base+"/changes", token("ana"), big), "too_big")
	w.want(413, w.call("POST", base+"/changes", token("ana"), `{"changes":[]}`+big), "too_big")
	w.want(413, w.call("POST", base+"/invites", token("ana"), big), "too_big")
	w.want(413, w.call("POST", base+"/keys", token("ana"), strings.Repeat(" ", keysBody+1)), "too_big")
	w.want(413, w.call("POST", "/v1/shared", "", big, "X-App-Transaction", "app-1"), "too_big")
	w.want(404, w.call("POST", base+"/changes", token("stranger"), big)) // who they are comes first

	for _, body := range []string{"", "null", "[]", "{", `{"changes":{}}`, `{"changes":[]} {}`, strings.Repeat("[", 60_000)} {
		if r := w.call("POST", base+"/changes", token("ana"), body); r.Code != 400 && !(body == "null" && r.Code == 200) {
			t.Errorf("%.20q = %d %s", body, r.Code, r.Body)
		}
	}
	for _, query := range []string{"", "?after=", "?after=-1", "?after=x", "?after=0&forgotten=x", "?after=99999999999999999999"} {
		w.want(400, w.call("GET", base+"/changes"+query, token("ana"), ""))
	}
	if p := w.page("ana", 1<<62); len(p.Changes) != 0 || p.Last != 1<<62 {
		t.Errorf("%+v", p)
	}
	w.want(200, w.fetch("ana", 9223372036854775807))
	for name, body := range map[string]map[string]string{
		"short ID":    {"id": "x", "member": id("m"), "token": token("m")},
		"path":        {"id": "../../../../etc/passwd", "member": id("m"), "token": token("m")},
		"short token": {"id": id("n"), "member": id("m"), "token": id("m")},
		"no token":    {"id": id("n"), "member": id("m")},
		"bad member":  {"id": id("n"), "member": id("m") + "=", "token": token("m")},
	} {
		if r := w.call("POST", "/v1/shared", "", body, "X-App-Transaction", "app-"+name); r.Code != 400 {
			t.Errorf("%s = %d", name, r.Code)
		}
	}
	w.wait(time.Minute)
	for name, c := range map[string]shared.KeyChange{
		"nothing":          {KeyNumber: 2},
		"tiny message":     {KeyNumber: 2, Messages: map[string]string{id("ana"): sealed(10)}},
		"huge message":     {KeyNumber: 2, Messages: map[string]string{id("ana"): sealed(16_434)}},
		"not base64":       {KeyNumber: 2, Messages: map[string]string{id("ana"): "????"}},
		"not an ID":        {KeyNumber: 2, Messages: map[string]string{id("ana"): sealed(1073), "x": sealed(1073)}},
		"stays and leaves": {KeyNumber: 2, Remove: []string{id("ana")}, Messages: map[string]string{id("ana"): sealed(1073)}},
	} {
		if r := w.call("POST", base+"/keys", token("ana"), c); r.Code != 400 {
			t.Errorf("%s = %d %s", name, r.Code, r.Body)
		}
	}
	// The biggest one there can be still fits.
	for n := range 5 {
		w.join(fmt.Sprint("p", n))
	}
	c := shared.KeyChange{KeyNumber: 2, Messages: map[string]string{id("ana"): sealed(16_433)}}
	for n := range 5 {
		c.Messages[id(fmt.Sprint("p", n))] = sealed(16_433)
	}
	w.want(204, w.call("POST", base+"/keys", token("ana"), c))
}

// Someone who writes all the time can't stop their own removal.
func TestSharedPause(t *testing.T) {
	t.Parallel()
	w := newWorld(t, "ben", "cara")
	stop, stopped := make(chan struct{}), make(chan struct{})
	go func() {
		defer close(stopped)
		for n := 1; ; n++ {
			select {
			case <-stop:
				return
			default:
				w.send("cara", fmt.Sprintf("done x cara c1 1 %d", n))
				w.wait(time.Second)
			}
		}
	}()
	w.want(204, w.about("ana", "cara", "pause"))
	last := w.page("ana", 0).Last
	for w.page("ana", last).Last != last { // one that was already on its way
		last = w.page("ana", last).Last
	}
	w.want(204, w.keys("ana", 2, last, []string{"ana", "ben"}, []string{"cara"}))
	close(stop)
	<-stopped
	w.want(410, w.send("cara", "done x cara c1 1 999999"), "removed")

	w.wait(time.Minute)
	w.want(204, w.about("ana", "ben", "pause"))
	w.want(409, w.send("ben", "done x ben b1 2 1"), "paused")
	w.wait(10 * time.Minute)
	w.want(200, w.send("ben", "done x ben b1 2 1"))
}

// For when there have been too many key changes for another one.
func TestSharedRemoveWithoutNewKeys(t *testing.T) {
	t.Parallel()
	w := newWorld(t, "ben")
	w.want(200, w.invite("ana", "open", 1))
	w.want(204, w.about("ana", "ben", "remove"))
	w.want(204, w.about("ana", "ben", "remove"))
	w.want(410, w.fetch("ben", 0), "removed")
	w.want(404, w.accept("open", "cara"))
}

// A snapshot was put back and nobody said so. The server can't be sure, so it only says it in the log.
func TestSharedNoticesAForgottenRestore(t *testing.T) {
	t.Parallel()
	w := newWorld(t)
	w.result(w.send("ana", "save s1 ana a1 1 1"))
	run := w.page("ana", 0).Run
	get := func(after int, run string) {
		t.Helper()
		w.want(200, w.call("GET", fmt.Sprintf("/v1/shared/%s/changes?after=%d&run=%s", id("dinners"), after, run), token("ana"), ""))
	}
	times := func() int { return strings.Count(w.log.String(), "ahead of the shared collections") }
	get(1, run)
	get(9, "another") // from before a restore that the server knows about
	get(9, "")
	if times() != 0 {
		t.Fatal(w.log.String())
	}
	get(9, run)
	get(9, run)
	if times() != 1 {
		t.Errorf("%d times", times())
	}
	w.wait(time.Hour)
	get(9, run)
	if times() != 2 || strings.Contains(w.log.String(), id("dinners")) || strings.Contains(w.log.String(), run) {
		t.Error(w.log.String())
	}
}

func TestSharedStartsPerMonth(t *testing.T) {
	t.Parallel()
	w := newWorld(t)
	usage, err := store.Open(filepath.Join(t.TempDir(), "usage.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer usage.Close()
	usage.Now, w.server.Usage = w.clock, usage
	w.wait(12 * 24 * time.Hour) // to January
	w.want(409, w.create("dinners", "zoe", "app-zoe"), "taken")
	for n := range createsPerMonth {
		if n%4 == 3 {
			w.wait(24 * time.Hour)
		}
		w.want(204, w.create(fmt.Sprint("c", n), "zoe", "app-zoe"))
	}
	w.wait(24 * time.Hour)
	w.want(429, w.create("one more", "zoe", "app-zoe"), "too_many_started")
	w.want(204, w.create("another", "yan", "app-yan"))
	w.wait(31 * 24 * time.Hour)
	w.want(204, w.create("one more", "zoe", "app-zoe"))
}

func TestSharedStopSharing(t *testing.T) {
	t.Parallel()
	w := newWorld(t, "ben", "cara")
	w.want(200, w.invite("ana", "open", 1))
	w.want(204, w.call("POST", "/v1/shared/"+id("dinners")+"/leave", token("cara"), ""))
	w.want(410, w.fetch("cara", 0), "left")
	w.want(204, w.call("DELETE", "/v1/shared/"+id("dinners"), token("ana"), ""))
	w.want(410, w.fetch("ben", 0), "ended")
	w.want(410, w.fetch("ana", 0), "ended")
	w.want(404, w.fetch("stranger", 0))
	w.want(404, w.accept("open", "dan"))
	w.want(409, w.create("dinners", "ana", "app-ana"), "taken")
}

// The log says what kind of request came and nothing about whose, however the address is written.
func TestSharedLogs(t *testing.T) {
	t.Parallel()
	w := newWorld(t, "ben")
	w.server.AppID = "ABCDE12345.com.example.shareme"
	w.result(w.send("ben", "save s1 ben b1 1 1"))
	w.want(200, w.invite("ana", "secret", 1))
	w.want(200, w.look("secret", token("invite secret"), "app-visitor"))
	w.want(404, w.look("secret", token("wrong"), "app-visitor"))
	w.want(204, w.keys("ana", 2, 1, []string{"ana"}, []string{"ben"}))
	collection := id("dinners")
	for _, path := range []string{
		"/v1/shared/" + collection, "/v1/shared/" + collection + "/", "/v1/shared/" + collection + "/nothing", "//v1/shared/" + collection + "/changes",
		"/v1/./shared/" + collection + "/changes?token=" + token("ana"), "/V1/SHARED/" + collection, "/v1/shared%2F" + collection, "/v1/join/" + collection + "/x",
		"/a%20/v1/shared/" + collection, "/j/" + collection, "/j/" + collection + "/x",
	} {
		for _, method := range []string{"GET", "POST", "DELETE", "PUT"} {
			w.call(method, path, token("ana"), "")
		}
	}
	db := w.server.Shared
	w.server.Shared = nil
	w.call("GET", "/v1/shared/"+collection+"/changes", token("ana"), "")
	w.server.Shared = db
	_ = db.Close()
	w.want(500, w.fetch("ana", 0))

	log := w.log.String()
	for _, want := range []string{`"path":"/v1/shared/{id}/changes"`, `"path":"/v1/join/{invite}/accept"`, `"path":"/j/{invite}"`, `"path":"unknown"`} {
		if !strings.Contains(log, want) {
			t.Errorf("no %s in the log", want)
		}
	}
	secrets := map[string]string{"collection": collection, "invite": id("invite secret"), "join token": token("invite secret"), "hash": hashed(token("invite secret")),
		"save": id("s1"), "phone": id("b1")}
	for _, name := range []string{"ana", "ben"} {
		secrets[name] = id(name)
		secrets[name+"'s token"] = token(name)
		sum := sha256.Sum256([]byte(name))
		secrets[name+"'s identity"] = fmt.Sprintf("%x", sum[:16])
	}
	for what, secret := range secrets {
		if strings.Contains(log, secret) || strings.Contains(log, secret[:10]) {
			t.Errorf("the log has the %s", what)
		}
	}
}

// Who someone is to Apple is only for counting, and must not end up in the file.
func TestSharedFileHasNoIdentities(t *testing.T) {
	t.Parallel()
	w := newWorld(t, "ben")
	_ = w.server.Shared.Close()
	raw, err := os.ReadFile(w.path)
	if err != nil {
		t.Fatal(err)
	}
	sum := sha256.Sum256([]byte("ben"))
	for what, secret := range map[string]string{"identity": fmt.Sprintf("%x", sum[:16]), "token": token("ben"), "join token": token("invite ben")} {
		if bytes.Contains(raw, []byte(secret)) {
			t.Errorf("the file has the %s", what)
		}
	}
	if !bytes.Contains(raw, []byte(id("ben"))) {
		t.Error("looked in the wrong place")
	}
}

func TestSharedErrorsAllHaveACode(t *testing.T) {
	codes := map[string]int{}
	for _, e := range sharedErrors {
		codes[e.code]++
		if e.status < 400 || e.status == http.StatusInternalServerError {
			t.Errorf("%v = %d", e.err, e.status)
		}
	}
	for code := range maps.Keys(codes) {
		if codes[code] != 1 {
			t.Errorf("%s twice", code)
		}
	}
}
