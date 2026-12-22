package extract

import (
	"context"
	"encoding/json"
	"errors"
	"strings"
	"sync"
	"testing"
	"testing/synctest"
	"time"
)

type stubFetcher struct{ page *Page }

func (s stubFetcher) Fetch(context.Context, string) (*Page, error) {
	if s.page == nil {
		return nil, errors.New("no page")
	}
	return s.page, nil
}

type stubModel struct {
	mu    sync.Mutex
	calls int
	seen  []Input
	ex    Extraction
	err   error
	delay time.Duration
}

func (m *stubModel) Extract(_ context.Context, in Input, _ *Page) (*Extraction, error) {
	time.Sleep(m.delay)
	m.mu.Lock()
	defer m.mu.Unlock()
	m.calls++
	m.seen = append(m.seen, in)
	if m.err != nil {
		return nil, m.err
	}
	ex := m.ex
	return &ex, nil
}

type memCache struct {
	mu   sync.Mutex
	data map[string][]byte
	ttl  map[string]time.Duration
}

func newMem() *memCache { return &memCache{data: map[string][]byte{}, ttl: map[string]time.Duration{}} }

func (c *memCache) Get(k string, out any) bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	raw, ok := c.data[k]
	return ok && json.Unmarshal(raw, out) == nil
}

func (c *memCache) Put(k string, v any, ttl time.Duration) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.data[k], _ = json.Marshal(v)
	c.ttl[k] = ttl
	return nil
}

type stubBudget struct {
	left    int
	refunds int
}

func (b *stubBudget) Reserve() (func(error), error) {
	if b.left == 0 {
		return nil, ErrBudget
	}
	b.left--
	return func(cause error) {
		if errors.Is(cause, ErrNotBilled) {
			b.left++
			b.refunds++
		}
	}, nil
}

const longCaption = "One-pan lemon orzo with parmesan, basil and a lot of butter. Full recipe is in the video."

func orzo() Extraction {
	var ex Extraction
	ex.Category, ex.Title = "recipe", "Lemon orzo"
	ex.Recipe.Ingredients = []string{"1 cup orzo", " ", "2 cups broth"}
	return ex
}

func TestOnePostCostsOneModelCallForEveryone(t *testing.T) {
	model := &stubModel{ex: orzo()}
	svc := NewService(stubFetcher{&Page{Description: longCaption, ImageURL: "https://img/x.jpg", Author: "chef.anna"}}, model, newMem(), 2)

	first, source, err := svc.Extract(context.Background(), Input{URL: "https://www.instagram.com/reel/abc/?igsh=anna"}, nil)
	if err != nil || source != SourceModel {
		t.Fatalf("source %q, err %v", source, err)
	}
	if first.Platform != "instagram" || first.Author != "@chef.anna" || len(first.Details.Recipe.Ingredients) != 2 || first.Details.Recipe.Steps == nil {
		t.Errorf("item = %+v", first)
	}
	// Someone else, another link shape, nothing left in their allowance: still answered.
	other, source, err := svc.Extract(context.Background(), Input{URL: "https://instagram.com/chef.anna/p/abc?igsh=ben"}, &stubBudget{})
	if err != nil || source != SourceCache || model.calls != 1 {
		t.Fatalf("source %q, calls %d, err %v", source, model.calls, err)
	}
	if other.SourceURL != "https://instagram.com/chef.anna/p/abc?igsh=ben" {
		t.Errorf("leaked another person's link: %q", other.SourceURL)
	}
}

func TestSimultaneousSharesShareOneCall(t *testing.T) {
	model := &stubModel{ex: orzo(), delay: 50 * time.Millisecond}
	svc := NewService(stubFetcher{&Page{Description: longCaption}}, model, newMem(), 8)
	var wg sync.WaitGroup
	for range 25 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			if _, _, err := svc.Extract(context.Background(), Input{URL: "https://www.tiktok.com/@a/video/1"}, nil); err != nil {
				t.Error(err)
			}
		}()
	}
	wg.Wait()
	if model.calls != 1 {
		t.Errorf("calls = %d, want 1", model.calls)
	}
}

func TestStructuredPagesNeedNoModel(t *testing.T) {
	recipe := `{"@graph":[{"@type":"WebPage"},{"@type":["Recipe"],"name":"Lemon &amp; Herb Chicken","recipeYield":["4","4 servings"],"totalTime":"PT1H15M",
	 "recipeIngredient":["2 chicken breasts","1 lemon"],"recipeInstructions":[{"@type":"HowToSection","itemListElement":[{"@type":"HowToStep","text":"Season."},{"@type":"HowToStep","text":"<b>Roast</b>."}]}]}]}`
	product := `{"@type":"Product","name":"Mug","brand":{"name":"Clay"},"offers":[{"price":28,"priceCurrency":"USD"}]}`
	model := &stubModel{}
	cache := newMem()
	get := func(url, ld string) *ParsedItem {
		t.Helper()
		item, source, err := NewService(stubFetcher{&Page{JSONLD: []string{ld}, SiteName: "Shop"}}, model, cache, 1).Extract(context.Background(), Input{URL: url}, &stubBudget{})
		if err != nil || source != SourceRules {
			t.Fatalf("source %q, err %v", source, err)
		}
		return item
	}
	r := get("https://food.example/chicken", recipe)
	if d := r.Details.Recipe; r.Title != "Lemon & Herb Chicken" || d.Servings != "4 servings" || d.TotalTime != "1 hr 15 min" || len(d.Steps) != 2 || d.Steps[1] != "Roast." {
		t.Errorf("recipe = %+v %+v", r, r.Details.Recipe)
	}
	p := get("https://shop.example/mug", product)
	if d := p.Details.Product; d.Price != "$28" || d.Brand != "Clay" || d.Store != "Shop" {
		t.Errorf("product = %+v", d)
	}
	if model.calls != 0 {
		t.Errorf("model called %d times", model.calls)
	}
	for k, ttl := range cache.ttl {
		if want := 30 * 24 * time.Hour; strings.Contains(k, "shop") && ttl >= want {
			t.Errorf("prices cached for %v", ttl)
		}
	}
	// Incomplete data must fall through to the model rather than being trusted.
	if ex := FromStructuredData(&Page{JSONLD: []string{`{"@type":"Recipe","name":"X","recipeIngredient":["a"]}`, `not json`}}, ""); ex != nil {
		t.Errorf("incomplete recipe accepted: %+v", ex)
	}
}

func TestTextFromAShareAnswersOnlyForThatText(t *testing.T) {
	model := &stubModel{ex: orzo()}
	cache := newMem()
	svc := NewService(stubFetcher{}, model, cache, 1) // the site blocks us, so only the shared text is readable
	in := Input{URL: "https://www.instagram.com/reel/abc/", Text: longCaption}
	ask := func(in Input, wantSource Source, wantCalls int) *ParsedItem {
		t.Helper()
		item, source, err := svc.Extract(context.Background(), in, nil)
		if err != nil || source != wantSource || model.calls != wantCalls {
			t.Fatalf("source %q (want %q), calls %d (want %d), err %v", source, wantSource, model.calls, wantCalls, err)
		}
		return item
	}
	ask(in, SourceModel, 1)
	// The caption every phone gets is the same, so a viral post still costs one call.
	for _, link := range []string{in.URL + "?igsh=ben", "https://instagram.com/p/abc", in.URL, in.URL} {
		if item := ask(Input{URL: link, Text: longCaption}, SourceCache, 1); item.RawText != longCaption || item.SourceURL != link {
			t.Errorf("item = %+v", item)
		}
	}
	// Anything else about the same post, true or false, private or not, neither gets that answer nor changes it.
	model.ex.Title = "Something false"
	other := Input{URL: in.URL, Text: longCaption + " My own note: Dana's birthday."}
	if item := ask(other, SourceModel, 2); item.Title != "Something false" {
		t.Errorf("title = %q", item.Title)
	}
	if item := ask(in, SourceCache, 2); item.Title != "Lemon orzo" {
		t.Errorf("one person's text changed another's answer: %q", item.Title)
	}
	// Nor does the same text about another post, or filed under another category.
	ask(Input{URL: "https://www.instagram.com/reel/other/", Text: longCaption}, SourceModel, 3)
	ask(Input{URL: in.URL, Text: longCaption, Category: "place"}, SourceModel, 4)
	// Someone who sends no text gets nothing that came from anyone's.
	if _, _, err := svc.Extract(context.Background(), Input{URL: in.URL}, nil); !errors.Is(err, ErrNothingToRead) {
		t.Errorf("err = %v", err)
	}
	for k, v := range cache.data {
		if strings.Contains(k+string(v), "parmesan") || strings.Contains(k+string(v), "Dana") || !strings.Contains(k, "|text|") {
			t.Errorf("stored the text itself: %s %s", k, v)
		}
		if cache.ttl[k] > 7*24*time.Hour {
			t.Errorf("kept for %v", cache.ttl[k])
		}
	}
}

func TestSimultaneousSharesOfTheSameTextShareOneCall(t *testing.T) {
	model := &stubModel{ex: orzo(), delay: 50 * time.Millisecond}
	svc := NewService(stubFetcher{}, model, newMem(), 8)
	var wg sync.WaitGroup
	for range 25 {
		wg.Go(func() {
			if _, _, err := svc.Extract(context.Background(), Input{URL: "https://www.instagram.com/reel/abc/", Text: longCaption}, nil); err != nil {
				t.Error(err)
			}
		})
	}
	wg.Wait()
	if model.calls != 1 {
		t.Errorf("calls = %d, want 1", model.calls)
	}
}

func TestTextWithoutALinkIsNeverStored(t *testing.T) {
	model, cache := &stubModel{ex: orzo()}, newMem()
	svc := NewService(nil, model, cache, 1)
	for range 2 {
		if _, source, err := svc.Extract(context.Background(), Input{Text: longCaption}, nil); err != nil || source != SourceModel {
			t.Fatalf("source %q, err %v", source, err)
		}
	}
	if len(cache.data) != 0 {
		t.Errorf("stored %v", cache.data)
	}
}

// countingFetcher answers by link, like a site whose short links lead to one post.
type countingFetcher struct {
	pages map[string]*Page
	seen  []string
}

func (f *countingFetcher) Fetch(_ context.Context, link string) (*Page, error) {
	f.seen = append(f.seen, link)
	if p := f.pages[link]; p != nil {
		return p, nil
	}
	return nil, errors.New("no page")
}

func TestShortLinksShareThePostsAnswer(t *testing.T) {
	const post = "https://www.tiktok.com/@a/video/12"
	page := &Page{FinalURL: post, Description: longCaption}
	fetcher := &countingFetcher{pages: map[string]*Page{
		"https://vm.tiktok.com/ZM1/": page, "https://www.tiktok.com/t/ZT2/": page, "https://bit.example/x": page, post: page,
	}}
	model := &stubModel{ex: orzo()}
	svc := NewService(fetcher, model, newMem(), 1)
	for i, link := range []string{"https://vm.tiktok.com/ZM1/", "https://www.tiktok.com/t/ZT2/", "https://bit.example/x", post + "?_t=1", "https://vm.tiktok.com/ZM1/"} {
		item, source, err := svc.Extract(context.Background(), Input{URL: link}, nil)
		if err != nil || (i > 0) != (source == SourceCache) || item.Platform != "tiktok" || item.SourceURL != link {
			t.Errorf("%s: source %q, err %v, item %+v", link, source, err, item)
		}
	}
	if model.calls != 1 || len(fetcher.seen) != 3 {
		t.Errorf("calls %d, fetched %v", model.calls, fetcher.seen)
	}
}

func TestPersonalTextIsLeftOutWhenThePageIsEnough(t *testing.T) {
	model := &stubModel{ex: orzo()}
	svc := NewService(nil, model, newMem(), 1)
	in := Input{URL: "https://www.instagram.com/reel/abc/"}
	// When the page itself is good enough, personal text isn't sent to the model at all.
	svc.Fetcher = stubFetcher{&Page{Description: longCaption + longCaption}}
	if _, _, err := svc.Extract(context.Background(), Input{URL: in.URL, Text: "for mum's birthday"}, nil); err != nil {
		t.Fatal(err)
	}
	if model.seen[0].Text != "" {
		t.Errorf("personal text reached the shared request: %q", model.seen[0].Text)
	}
}

func TestNothingToReadSkipsTheModel(t *testing.T) {
	model := &stubModel{}
	svc := NewService(stubFetcher{&Page{Description: "🔥🔥 #fyp"}}, model, newMem(), 1)
	_, _, err := svc.Extract(context.Background(), Input{URL: "https://www.tiktok.com/@a/video/2"}, nil)
	if !errors.Is(err, ErrNothingToRead) || model.calls != 0 {
		t.Errorf("err %v, calls %d", err, model.calls)
	}
	if _, _, err := svc.Extract(context.Background(), Input{}, nil); !errors.Is(err, ErrEmptyInput) {
		t.Errorf("err = %v", err)
	}
}

func TestOnlyFreeFailuresAreRefunded(t *testing.T) {
	for cause, refunds := range map[error]int{ErrRefused: 0, ErrNotBilled: 1, ErrOurFailure: 0, context.Canceled: 0} {
		svc := NewService(nil, &stubModel{err: cause}, nil, 1)
		b := &stubBudget{left: 1}
		if _, _, err := svc.Extract(context.Background(), Input{Text: longCaption}, b); !errors.Is(err, cause) {
			t.Errorf("err = %v", err)
		}
		if b.left != refunds || b.refunds != refunds {
			t.Errorf("%v: budget = %+v", cause, b)
		}
	}
	svc := NewService(nil, &stubModel{}, nil, 1)
	if _, _, err := svc.Extract(context.Background(), Input{Text: longCaption}, &stubBudget{}); !errors.Is(err, ErrBudget) {
		t.Errorf("err = %v, want ErrBudget", err)
	}
}

func TestCategoryOverrideAndJSONShape(t *testing.T) {
	var ex Extraction
	ex.Category, ex.Title, ex.Trip.DurationDays = "idea", "Road trip", 3
	text := "Zion to Bryce to Capitol Reef in three slow days"
	item, _, err := NewService(nil, &stubModel{ex: ex}, nil, 1).Extract(context.Background(), Input{Text: text, Category: "trip"}, nil)
	if err != nil {
		t.Fatal(err)
	}
	data, _ := json.Marshal(item)
	for _, want := range []string{`"category":"trip"`, `"stops":[]`, `"durationDays":3`, `"platform":"text"`, `"rawText":"` + text} {
		if !strings.Contains(string(data), want) {
			t.Errorf("JSON %s missing %s", data, want)
		}
	}
}

func TestCanonicalKey(t *testing.T) {
	same := [][]string{
		{"https://www.instagram.com/reel/C4x_-/?igsh=1", "https://instagram.com/p/C4x_-", "https://www.instagram.com/chef/reel/C4x_-/"},
		{"https://youtu.be/abc?si=1", "https://www.youtube.com/watch?v=abc&feature=share", "https://m.youtube.com/shorts/abc"},
		{"https://www.tiktok.com/@a/video/12?_t=1", "https://m.tiktok.com/@a/video/12", "https://www.tiktok.com/@/video/12", "https://m.tiktok.com/v/12.html"},
		{"https://www.shop.com/a/?utm_source=x&id=2", "http://shop.com/a?id=2"},
	}
	seen := map[string]bool{}
	for _, group := range same {
		want := CanonicalKey(group[0])
		if want == "" || seen[want] {
			t.Errorf("bad key %q for %s", want, group[0])
		}
		seen[want] = true
		for _, u := range group {
			if got := CanonicalKey(u); got != want {
				t.Errorf("CanonicalKey(%s) = %q, want %q", u, got, want)
			}
		}
	}
	if CanonicalKey("https://shop.com/a?id=1") == CanonicalKey("https://shop.com/a?id=2") {
		t.Error("different products share a key")
	}
	if CanonicalKey("file:///etc/passwd") != "" || CanonicalKey("") != "" {
		t.Error("non-web links must have no key")
	}
}

func TestLinksThatDoNotNameAPostYet(t *testing.T) {
	for _, u := range []string{"https://vm.tiktok.com/ZM1/", "https://vt.tiktok.com/ZS2/", "https://www.tiktok.com/t/ZT3/",
		"https://www.instagram.com/share/reel/BAx/", "https://www.instagram.com/share/p/BAx", "https://pin.it/abc", "https://food.example/a"} {
		if namesPost(u) || postURL(u) != "" {
			t.Errorf("%s names a post", u)
		}
	}
	for end, want := range map[string]string{
		"https://www.tiktok.com/@a/video/12?sec_user_id=anna":                                       "https://www.tiktok.com/@a/video/12",
		"http://www.youtube.com/watch?list=mine&v=abc&t=3":                                          "https://www.youtube.com/watch?v=abc",
		"https://www.instagram.com/accounts/login/?next=%2Freel%2FC4x%2F%3Figsh%3D1":                "https://www.instagram.com/reel/C4x/",
		"https://www.tiktok.com/login?redirect_url=https%3A%2F%2Fwww.tiktok.com%2F%40a%2Fvideo%2F1": "https://www.tiktok.com/@a/video/1",
		"https://evil.example/login?next=https://www.instagram.com/reel/C4x/":                       "",
		"https://www.instagram.com/accounts/login/?next=//evil.example/reel/C4x/":                   "",
		"https://www.instagram.com/chef/?next=/reel/C4x/":                                           "",
	} {
		if got := followedTo(end); got != want {
			t.Errorf("followedTo(%s) = %q, want %q", end, got, want)
		}
	}
}

func TestAddressChecks(t *testing.T) {
	for _, a := range []string{"127.0.0.1:80", "10.0.0.1:80", "169.254.169.254:80", "100.100.100.200:80", "[::1]:80",
		"[::ffff:10.0.0.1]:80", "[64:ff9b::a00:1]:80", "[2002:a00:1::]:80", "0.0.0.0:80", "[fd00::1]:443"} {
		if refusePrivate("tcp", a, nil) == nil {
			t.Errorf("%s allowed", a)
		}
	}
	if err := refusePrivate("tcp", "93.184.216.34:443", nil); err != nil {
		t.Error(err)
	}
	for _, u := range []string{"http://example.com:6379/", "http://user:pw@example.com/", "gopher://example.com/"} {
		if _, err := NewFetcher().Fetch(context.Background(), u); err == nil {
			t.Errorf("%s allowed", u)
		}
	}
}

func TestWaitingInLineIsNotCharged(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		svc := NewService(nil, &stubModel{ex: orzo(), delay: 40 * time.Second}, nil, 1)
		go func() { _, _, _ = svc.Extract(context.Background(), Input{Text: longCaption + " 1"}, nil) }()
		synctest.Wait()
		b := &stubBudget{left: 1}
		if _, _, err := svc.Extract(context.Background(), Input{Text: longCaption + " 2"}, b); !errors.Is(err, ErrBusy) || b.left != 1 {
			t.Errorf("err %v, left %d", err, b.left)
		}
		time.Sleep(time.Minute)
	})
}
