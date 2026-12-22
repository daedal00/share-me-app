package extract

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"
	"unicode/utf8"
)

// Everything taken from a page is stored for everyone and put in a prompt we pay for, and a page can be 2 MB.
func TestHugePagesStaySmall(t *testing.T) {
	big := strings.Repeat("日本語 &amp;", 25_000)
	for name, doc := range map[string]string{
		"description": `<meta property="og:title" content="t"><meta property="og:description" content="` + big + `">`,
		"title":       `<title>` + big + `</title><meta property="og:description" content="` + longCaption + `">`,
		"other":       `<meta name="author" content="` + big + `"><meta property="og:site_name" content="` + big + `"><meta property="og:image" content="https://x/` + big + `"><meta property="og:description" content="` + longCaption + `">`,
		"data":        `<title>t</title><p>` + longCaption + `</p>` + strings.Repeat(`<script type="application/ld+json">{"a":"`+big+`"}</script>`, 4),
		"recipe":      `<title>t</title><script type="application/ld+json">{"@type":"Recipe","name":"` + strings.Repeat("n", 20_000) + `","recipeIngredient":[` + strings.Repeat(`"1 egg",`, 3_000) + `"salt"],"recipeInstructions":"` + strings.Repeat("Stir it well.<br>", 5000) + `"}</script>`,
	} {
		ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { _, _ = w.Write([]byte(doc)) }))
		model := &promptModel{}
		cache := &sizeCache{}
		svc := NewService(&Fetcher{Client: ts.Client(), AllowAnyPort: true}, model, cache, 1)
		item, _, err := svc.Extract(context.Background(), Input{URL: ts.URL + "/p"}, nil)
		ts.Close()
		if err != nil {
			t.Errorf("%s: %v", name, err)
			continue
		}
		if cache.largest == 0 || cache.largest > 64<<10 || model.largest > 64<<10 {
			t.Errorf("%s: stored %d bytes, prompt %d bytes", name, cache.largest, model.largest)
		}
		if !utf8.ValidString(item.RawText) || !utf8.ValidString(item.Title) {
			t.Errorf("%s: cut in the middle of a character", name)
		}
	}
}

// The model's own answer is stored too, and a page can talk it into rambling.
func TestHugeAnswersStaySmall(t *testing.T) {
	big, many := strings.Repeat("é", 100_000), make([]string, 50_000)
	for i := range many {
		many[i] = "x"
	}
	for _, category := range []string{CategoryRecipe, CategoryPlace, CategoryProduct, CategoryTrip, CategoryIdea} {
		ex := &Extraction{Category: category, Title: big, Summary: big}
		ex.Recipe.Ingredients, ex.Recipe.Steps, ex.Recipe.Servings, ex.Recipe.TotalTime = many, []string{big, "ok"}, big, big
		ex.Place.Name, ex.Place.Address, ex.Place.City, ex.Place.Kind = big, big, big, big
		ex.Product.Price, ex.Product.Store, ex.Product.Brand = big, big, big
		ex.Trip.Stops, ex.Trip.DurationDays = many, 1<<40
		raw, _ := json.Marshal(Build(Input{Text: big}, nil, ex))
		if len(raw) > 64<<10 || !utf8.Valid(raw) || strings.Contains(string(raw), `\ufffd`) {
			t.Errorf("%s: %d bytes", category, len(raw))
		}
	}
}

func TestLongLinksAreRefusedByTheService(t *testing.T) {
	svc := NewService(nil, &stubModel{}, nil, 1)
	for _, link := range []string{"https://example.com/" + strings.Repeat("a", MaxURL), "https://" + strings.Repeat("a", 300) + ".com/"} {
		if _, _, err := svc.Extract(context.Background(), Input{URL: link, Text: longCaption}, nil); !errors.Is(err, ErrBadLink) {
			t.Errorf("err = %v", err)
		}
	}
}

func TestRedirectsToLongAddressesAreRefused(t *testing.T) {
	for _, link := range []string{"https://example.com/" + strings.Repeat("a", MaxURL), "https://" + strings.Repeat("a", 300) + ".com/"} {
		u, err := url.Parse(link)
		if err != nil {
			t.Fatal(err)
		}
		if checkURL(u) == nil {
			t.Errorf("allowed %d bytes", len(link))
		}
	}
}

// The same limits hold on the way through a short link, for the note of where it led, and for an answer made from
// the text a phone sent.
func TestFollowedLinksAndTextStaySmall(t *testing.T) {
	big := strings.Repeat("日本語 &amp;", 25_000)
	long := strings.Repeat("a", 3000)
	f := fakeWeb(t, func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.URL.Path == "/post":
			http.Redirect(w, r, "https://www.tiktok.com/@chef/video/123?x="+strings.Repeat("a", 1500), http.StatusFound)
		case r.URL.Path == "/far":
			http.Redirect(w, r, "https://www.instagram.com/p/"+long+"/", http.StatusFound)
		case r.URL.Path == "/login":
			http.Redirect(w, r, "https://www.instagram.com/accounts/login/?next="+url.QueryEscape("https://www.instagram.com/p/"+long+"/"), http.StatusFound)
		case strings.HasSuffix(r.URL.Path, "/oembed"):
			_, _ = fmt.Fprintf(w, `{"title":%q,"author_name":%q,"provider_name":%q,"thumbnail_url":%q}`, big, big, big, "https://x/"+big)
		default:
			_, _ = fmt.Fprintf(w, `<title>%s</title><meta property="og:description" content="%s"><meta name="author" content="%s">`, big, big, big)
		}
	})
	for name, in := range map[string]Input{
		"followed":            {URL: "https://vm.tiktok.com/post"},
		"to a long address":   {URL: "https://vm.tiktok.com/far", Text: big},
		"login, long address": {URL: "https://vm.tiktok.com/login", Text: big},
		"text only":           {URL: "https://www.instagram.com/p/x/", Text: strings.Repeat("words ", 100_000)},
	} {
		model, cache := &promptModel{}, &sizeCache{}
		svc := NewService(f, model, cache, 1)
		_, _, err := svc.Extract(context.Background(), in, nil)
		if err != nil || model.largest == 0 {
			t.Errorf("%s: %v, prompt %d", name, err, model.largest)
		}
		if cache.largest > 64<<10 || cache.longestKey > 2*MaxURL || model.largest > 64<<10 {
			t.Errorf("%s: stored %d bytes, key %d, prompt %d", name, cache.largest, cache.longestKey, model.largest)
		}
	}
}

// Escaping can make a link several times longer than what was sent, and it becomes a key and a request.
func TestLinksThatGrowAreRefused(t *testing.T) {
	svc := NewService(nil, &stubModel{}, nil, 1)
	link := "https://example.com/?q=" + strings.Repeat("漢", 600)
	if _, _, err := svc.Extract(context.Background(), Input{URL: link, Text: longCaption}, nil); !errors.Is(err, ErrBadLink) {
		t.Errorf("err = %v", err)
	}
}

type promptModel struct{ largest int }

func (m *promptModel) Extract(_ context.Context, in Input, page *Page) (*Extraction, error) {
	m.largest = max(m.largest, len(buildPrompt(in, page)))
	return &Extraction{Category: CategoryIdea}, nil
}

type sizeCache struct{ largest, longestKey int }

func (c *sizeCache) Get(string, any) bool { return false }
func (c *sizeCache) Put(key string, value any, _ time.Duration) error {
	raw, err := json.Marshal(value)
	if err != nil {
		return fmt.Errorf("put: %w", err)
	}
	c.largest, c.longestKey = max(c.largest, len(key)+len(raw)), max(c.longestKey, len(key))
	return nil
}
