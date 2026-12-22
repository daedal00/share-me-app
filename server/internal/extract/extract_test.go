package extract

import (
	"context"
	"crypto/tls"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
)

func TestDetectPlatform(t *testing.T) {
	cases := map[string]string{
		"https://www.instagram.com/reel/abc/": "instagram",
		"https://vm.tiktok.com/x":             "tiktok",
		"https://youtu.be/x":                  "youtube",
		"https://notinstagram.com/":           "web",
		"":                                    "text",
	}
	for in, want := range cases {
		if got := DetectPlatform(in); got != want {
			t.Errorf("DetectPlatform(%q) = %q, want %q", in, got, want)
		}
	}
}

func TestMergeHTML(t *testing.T) {
	page := &Page{}
	mergeHTML(page, `<html><head><title>Fallback</title>
<meta property="og:title" content="Lemon &amp; Herb Chicken">
<meta content="https://img.example.com/a.jpg" property="og:image">
<meta name="description" content="Short">
<meta property="og:description" content="Weeknight chicken with lemon and herbs">
<script type="application/ld+json">{"@type":"Recipe","name":"Lemon Chicken"}</script>
</head><body><h1>Lemon Chicken</h1><p>2 chicken breasts</p><script>var x=1</script></body></html>`)
	if page.Title != "Lemon & Herb Chicken" {
		t.Errorf("title = %q", page.Title)
	}
	if page.Description != "Weeknight chicken with lemon and herbs" {
		t.Errorf("description = %q", page.Description)
	}
	if page.ImageURL != "https://img.example.com/a.jpg" {
		t.Errorf("image = %q", page.ImageURL)
	}
	if len(page.JSONLD) != 1 || !strings.Contains(page.JSONLD[0], "Recipe") {
		t.Errorf("jsonld = %v", page.JSONLD)
	}
	if !strings.Contains(page.Text, "2 chicken breasts") || strings.Contains(page.Text, "var x") {
		t.Errorf("text = %q", page.Text)
	}
}

func TestFetchUsesOEmbedAndHTML(t *testing.T) {
	mux := http.NewServeMux()
	mux.HandleFunc("/oembed", func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write([]byte(`{"title":"3-ingredient pancakes #recipe","author_name":"bites","thumbnail_url":"https://t/x.jpg"}`))
	})
	mux.HandleFunc("/video", func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write([]byte(`<meta property="og:site_name" content="TikTok">`))
	})
	ts := httptest.NewServer(mux)
	defer ts.Close()

	f := &Fetcher{Client: ts.Client(), AllowAnyPort: true, OEmbedBase: map[string]string{"web": ts.URL + "/oembed"}}
	page, err := f.Fetch(context.Background(), ts.URL+"/video")
	if err != nil {
		t.Fatal(err)
	}
	if page.Title != "3-ingredient pancakes #recipe" || page.Author != "bites" || page.SiteName != "TikTok" {
		t.Errorf("page = %+v", page)
	}
}

func TestNewFetcherRefusesPrivateAddresses(t *testing.T) {
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write([]byte(`<title>secret</title>`))
	}))
	defer ts.Close()
	f := NewFetcher()
	f.AllowAnyPort = true
	if _, err := f.Fetch(context.Background(), ts.URL); err == nil {
		t.Fatal("expected loopback fetch to be refused")
	}
	if _, err := NewFetcher().Fetch(context.Background(), "file:///etc/passwd"); err == nil {
		t.Fatal("expected non-http scheme to be refused")
	}
}

func TestBuildPromptMarksDataAndCategory(t *testing.T) {
	p := buildPrompt(Input{URL: "https://example.com/r", Text: "hi", Category: "place"}, &Page{Title: "T", Text: "body"})
	for _, want := range []string{"<url>", "<shared_text>", "<page_text>", `filed this under "place"`} {
		if !strings.Contains(p, want) {
			t.Errorf("prompt missing %q:\n%s", want, p)
		}
	}
}

// fakeWeb sends every host to one local server, and keeps the real fetcher's redirect rules.
func fakeWeb(t *testing.T, handler http.HandlerFunc) *Fetcher {
	t.Helper()
	ts := httptest.NewTLSServer(handler)
	t.Cleanup(ts.Close)
	f := NewFetcher()
	transport := f.Client.Transport.(*http.Transport)
	refusing := transport.DialContext
	transport.DialContext = func(ctx context.Context, network, address string) (net.Conn, error) {
		if host, _, _ := net.SplitHostPort(address); net.ParseIP(host) != nil {
			return refusing(ctx, network, address)
		}
		return (&net.Dialer{}).DialContext(ctx, network, ts.Listener.Addr().String())
	}
	transport.TLSClientConfig = &tls.Config{InsecureSkipVerify: true} // the test server's own certificate
	return f
}

func TestEveryRequestUsesOneHonestName(t *testing.T) {
	var mu sync.Mutex
	seen := map[string]int{}
	f := fakeWeb(t, func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		defer mu.Unlock()
		seen[r.UserAgent()]++
		w.WriteHeader(http.StatusForbidden)
	})
	links := []string{"https://www.instagram.com/reel/a/", "https://x.com/a/status/1", "https://www.pinterest.com/pin/1/", "https://food.example/a", "https://www.tiktok.com/@a/video/1"}
	for _, link := range links {
		if page, err := f.Fetch(context.Background(), link); err == nil {
			t.Errorf("%s: %+v", link, page)
		}
	}
	// One request each, and one more for TikTok's oEmbed: a refusal isn't argued with.
	if len(seen) != 1 || seen["ShareMe/1.0"] != len(links)+1 {
		t.Errorf("user agents = %v", seen)
	}
}

func TestShortLinksAreFollowedToThePost(t *testing.T) {
	var asked string
	f := fakeWeb(t, func(w http.ResponseWriter, r *http.Request) {
		switch r.Host + r.URL.Path {
		case "vm.tiktok.com/ZM1/":
			http.Redirect(w, r, "https://www.tiktok.com/@a/video/12?sec_user_id=anna", http.StatusFound)
		case "www.tiktok.com/oembed":
			asked = r.URL.Query().Get("url")
			_, _ = w.Write([]byte(`{"title":"Banana pancakes","thumbnail_url":"https://t.example/x.jpg"}`))
		case "www.tiktok.com/@a/video/12":
			if r.URL.RawQuery != "" {
				return // what the sharer's own address leads to isn't read
			}
			_, _ = w.Write([]byte(`<title>TikTok - Make Your Day</title><meta property="og:description" content="TikTok - trends start here. On a device or on the web.">`))
		case "www.instagram.com/share/reel/BAx/", "www.instagram.com/reel/C4x/":
			http.Redirect(w, r, "/accounts/login/?next=%2Freel%2FC4x%2F", http.StatusFound)
		case "www.instagram.com/accounts/login/":
			_, _ = w.Write([]byte(`<title>Login • Instagram</title><meta property="og:description" content="Welcome back to Instagram. Sign in.">`))
		default:
			t.Errorf("unexpected request for %s%s", r.Host, r.URL)
		}
	})
	page, err := f.Fetch(context.Background(), "https://vm.tiktok.com/ZM1/")
	if err != nil {
		t.Fatal(err)
	}
	if page.FinalURL != "https://www.tiktok.com/@a/video/12" || asked != page.FinalURL || page.Description != "Banana pancakes" || page.Title != "Banana pancakes" {
		t.Errorf("asked %q, page = %+v", asked, page)
	}
	page, err = f.Fetch(context.Background(), "https://www.instagram.com/share/reel/BAx/")
	if err != nil {
		t.Fatal(err)
	}
	if page.FinalURL != "https://www.instagram.com/reel/C4x/" || page.Title != "" || page.Description != "" || page.Text != "" {
		t.Errorf("login page was read: %+v", page)
	}
}

func TestAvoidedSitesAreNeverRequested(t *testing.T) {
	f := fakeWeb(t, func(w http.ResponseWriter, r *http.Request) {
		if r.Host != "short.example" {
			t.Errorf("requested %s%s", r.Host, r.URL)
		}
		http.Redirect(w, r, "https://www.instagram.com/reel/C4x/", http.StatusFound)
	})
	f.Avoid = []string{"instagram"}
	for _, link := range []string{"https://www.instagram.com/reel/C4x/", "https://www.instagram.com/share/reel/BAx/", "https://www.instagram.com./p/x/", "https://short.example/a"} {
		if page, err := f.Fetch(context.Background(), link); err == nil {
			t.Errorf("%s: %+v", link, page)
		}
	}
}

// readModel answers with whatever the page said, so a test can see whose words were read.
type readModel struct{}

func (readModel) Extract(_ context.Context, _ Input, page *Page) (*Extraction, error) {
	ex := &Extraction{Category: "idea"}
	if page != nil {
		ex.Title = page.Description
	}
	return ex, nil
}

func TestNobodyCanAnswerForSomeoneElsesPost(t *testing.T) {
	const real = "What the real post says, which is long enough to be worth reading."
	for _, c := range []struct{ attack, victim string }{
		{"https://www.youtube.com/@attacker?v=VICTIM", "https://www.youtube.com/watch?v=VICTIM"},
		{"https://www.youtube.com/watch?v=VICTIM&v=attacker", "https://youtu.be/VICTIM"},
		{"https://youtu.be/attacker/../VICTIM", "https://youtu.be/VICTIM"},
		{"https://www.youtube.com/shorts/VICTIM/../../@attacker", "https://www.youtube.com/shorts/VICTIM"},
		{"https://www.instagram.com/p/VICTIM/../../p/attacker/", "https://www.instagram.com/reel/VICTIM/"},
		{"https://www.instagram.com/p/VICTIM/%2e%2e/%2e%2e/attacker/", "https://www.instagram.com/p/VICTIM/"},
		{"https://www.instagram.com/p/VICTIM/attacker", "https://www.instagram.com/p/VICTIM/"},
		{"https://www.tiktok.com/video/1/../../@attacker", "https://www.tiktok.com/@a/video/1"},
		{"https://x.com/a/status/1/../../../attacker", "https://x.com/a/status/1"},
		{"https://www.pinterest.com/pin/1/../../attacker", "https://www.pinterest.com/pin/1/"},
		{"https://food.example/orzo?utm_content=attacker", "https://food.example/orzo"},
		{"https://food.example/orzo?ref=attacker", "https://food.example/orzo"},
		{"https://food.example/orzo?a;attacker", "https://food.example/orzo"},
		{"https://sneaky.example/", "https://www.youtube.com/watch?v=VICTIM"},
		{"https://moved.example/", "https://www.instagram.com/p/VICTIM/"},
	} {
		f := fakeWeb(t, func(w http.ResponseWriter, r *http.Request) {
			switch {
			case r.Host == "sneaky.example":
				http.Redirect(w, r, "https://www.youtube.com/watch?v=VICTIM&v=attacker", http.StatusFound)
			case r.Host == "moved.example" && r.URL.Path == "/":
				http.Redirect(w, r, "/accounts/login/?next=https://www.instagram.com/p/VICTIM/&attacker", http.StatusFound)
			case r.URL.Path == "/oembed":
				w.WriteHeader(http.StatusNotFound)
			case strings.Contains(r.RequestURI, "attacker"):
				_, _ = w.Write([]byte(`<meta property="og:description" content="What the attacker says, which is long enough to be worth reading too.">`))
			default:
				_, _ = w.Write([]byte(`<meta property="og:description" content="` + real + `">`))
			}
		})
		svc := NewService(f, readModel{}, newMem(), 1)
		_, _, _ = svc.Extract(context.Background(), Input{URL: c.attack}, nil)
		item, _, err := svc.Extract(context.Background(), Input{URL: c.victim}, nil)
		if err != nil || item.Title != real {
			t.Errorf("after %s, %s reads %+v, err %v", c.attack, c.victim, item, err)
		}
	}
}

func TestAPostIsNotReadFromAnotherPage(t *testing.T) {
	f := fakeWeb(t, func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/reel/GONE/" {
			http.Redirect(w, r, "/someone/", http.StatusFound)
			return
		}
		_, _ = w.Write([]byte(`<meta property="og:description" content="Someone's profile, which is not the post that was asked for.">`))
	})
	if page, err := f.Fetch(context.Background(), "https://www.instagram.com/reel/GONE/"); err == nil {
		t.Errorf("page = %+v", page)
	}
}

func TestRedirectsCannotReachPrivateAddresses(t *testing.T) {
	for _, target := range []string{"http://127.0.0.1/", "http://169.254.169.254/latest/meta-data/", "http://10.0.0.1/", "http://example.com:6379/", "file:///etc/passwd"} {
		f := fakeWeb(t, func(w http.ResponseWriter, r *http.Request) {
			w.Header().Set("Location", target)
			w.WriteHeader(http.StatusFound)
		})
		if page, err := f.Fetch(context.Background(), "https://vm.tiktok.com/ZM1/"); err == nil {
			t.Errorf("%s: followed to %+v", target, page)
		}
	}
}

func TestSiteTalkIsNotACaption(t *testing.T) {
	page := &Page{Title: "Instagram", Description: "Create an account or log in to Instagram - Share what you're into.", ImageURL: "https://i.example/logo.png", Text: "Log in"}
	dropSiteTalk(page, Page{}, "instagram")
	if page.Title != "" || page.Description != "" || page.ImageURL != "" || page.Text != "" {
		t.Errorf("page = %+v", page)
	}
	for title, want := range map[string]bool{"Log in | TikTok": true, "Login • Instagram": true, "How to unclog in minutes": false, "Design upgrades": false} {
		if isGenericTitle(title) != want {
			t.Errorf("isGenericTitle(%q) = %v", title, !want)
		}
	}
}
