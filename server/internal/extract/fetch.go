package extract

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"html"
	"io"
	"net"
	"net/http"
	"net/url"
	"regexp"
	"slices"
	"strings"
	"syscall"
	"time"
)

// Page is everything we could read about a link without logging in.
type Page struct {
	FinalURL    string
	Title       string
	Description string
	ImageURL    string
	SiteName    string
	Author      string
	JSONLD      []string // raw schema.org blocks
	Text        string   // visible page text, collapsed and truncated
}

// Platform values match ShareMeKit.SourcePlatform.
func DetectPlatform(raw string) string {
	u, err := url.Parse(raw)
	if raw == "" || err != nil || u.Host == "" {
		return "text"
	}
	host := strings.TrimSuffix(strings.ToLower(u.Hostname()), ".") // the dot changes nothing about where it leads
	is := func(domain string) bool { return host == domain || strings.HasSuffix(host, "."+domain) }
	switch {
	case is("instagram.com") || is("instagr.am"):
		return "instagram"
	case is("tiktok.com"):
		return "tiktok"
	case is("youtube.com") || is("youtu.be"):
		return "youtube"
	case is("pinterest.com") || is("pin.it"):
		return "pinterest"
	case is("twitter.com") || is("x.com"):
		return "x"
	}
	return "web"
}

const (
	// Who is asking, on every request. The app uses the same name. A site that turns it away has made
	// its choice, so there's no second attempt under another one.
	userAgent = "ShareMe/1.0"
	maxBody   = 2 << 20
	maxText   = 12000
)

// Fetcher reads Open Graph, oEmbed and JSON-LD metadata.
type Fetcher struct {
	Client *http.Client
	// AllowAnyPort is for tests, whose servers listen on random ports.
	AllowAnyPort bool
	// OEmbedBase overrides oEmbed endpoints in tests.
	OEmbedBase map[string]string
	// Avoid lists platforms this server never requests, not even when a redirect leads there.
	Avoid []string
}

var errAvoided = errors.New("this server doesn't read that site")

func (f *Fetcher) avoids(rawURL string) bool { return slices.Contains(f.Avoid, DetectPlatform(rawURL)) }

// NewFetcher returns a fetcher that refuses to connect to private, loopback and
// link-local addresses, so a shared link can't be used to probe the server's network.
func NewFetcher() *Fetcher {
	dialer := &net.Dialer{Timeout: 5 * time.Second, Control: refusePrivate}
	transport := http.DefaultTransport.(*http.Transport).Clone()
	transport.DialContext = dialer.DialContext
	transport.Proxy = nil // a proxy would make the address check meaningless
	f := &Fetcher{}
	f.Client = &http.Client{
		Timeout:   10 * time.Second,
		Transport: transport,
		CheckRedirect: func(req *http.Request, via []*http.Request) error {
			if len(via) >= 5 {
				return errors.New("too many redirects")
			}
			if f.avoids(req.URL.String()) {
				return errAvoided
			}
			return checkURL(req.URL)
		},
	}
	return f
}

var errPrivateAddress = errors.New("refusing to connect to a private address")

// checkURL allows only plain web addresses: http(s), standard ports, no embedded credentials.
func checkURL(u *url.URL) error {
	if u.Scheme != "http" && u.Scheme != "https" {
		return errors.New("unsupported scheme")
	}
	if len(u.Host) > maxHost || len(u.String()) > MaxURL {
		return errors.New("address too long")
	}
	if u.User != nil || u.Host == "" {
		return errors.New("unsupported address")
	}
	if p := u.Port(); p != "" && p != "80" && p != "443" {
		return errors.New("unsupported port")
	}
	return nil
}

// Ranges net.IP's helpers don't cover: carrier NAT, "this network", benchmarking, reserved,
// a cloud host's internal service, and IPv6 forms that embed an IPv4 address (6to4, Teredo).
var blockedNets = func() []*net.IPNet {
	var out []*net.IPNet
	for _, c := range []string{"0.0.0.0/8", "100.64.0.0/10", "168.63.129.16/32", "192.0.0.0/24", "192.88.99.0/24",
		"198.18.0.0/15", "240.0.0.0/4", "2002::/16", "2001::/32", "2001:db8::/32"} {
		_, n, err := net.ParseCIDR(c)
		if err != nil {
			panic(err)
		}
		out = append(out, n)
	}
	return out
}()

func refusePrivate(_, address string, _ syscall.RawConn) error {
	host, _, err := net.SplitHostPort(address)
	if err != nil {
		return err
	}
	ip := net.ParseIP(host)
	if ip == nil || ip.IsLoopback() || ip.IsPrivate() || ip.IsLinkLocalUnicast() || ip.IsLinkLocalMulticast() ||
		ip.IsUnspecified() || ip.IsMulticast() || ip.Equal(net.IPv4bcast) {
		return errPrivateAddress
	}
	// The public IPv6 internet is 2000::/3. Everything else is internal, or another way to write an IPv4 address.
	if ip.To4() == nil && ip[0]&0xe0 != 0x20 {
		return errPrivateAddress
	}
	for _, n := range blockedNets {
		if n.Contains(ip) {
			return errPrivateAddress
		}
	}
	return nil
}

func (f *Fetcher) Fetch(ctx context.Context, rawURL string) (*Page, error) {
	u, err := url.Parse(rawURL)
	if err != nil || len(rawURL) > MaxURL {
		return nil, errors.New("unsupported url")
	}
	if err := checkURL(u); err != nil && !f.AllowAnyPort {
		return nil, err
	}
	if f.avoids(rawURL) {
		return nil, errAvoided
	}
	if !namesPost(rawURL) {
		return f.fetchUnnamed(ctx, rawURL)
	}

	// A post is always read from its own address, whatever else the link said.
	link := postURL(rawURL)
	page := &Page{FinalURL: link}
	var errs []error
	platform := DetectPlatform(link)
	if endpoint := f.oembedEndpoint(platform, link); endpoint != "" {
		if err := f.fetchOEmbed(ctx, endpoint, page); err != nil {
			errs = append(errs, err)
		}
	}
	body, end, err := f.follow(ctx, link)
	if err == nil && CanonicalKey(end) != CanonicalKey(link) {
		err = errors.New("the site showed something else") // a home page or a profile, say
	}
	if err == nil {
		fromOEmbed := *page
		mergeHTML(page, body)
		dropSiteTalk(page, fromOEmbed, platform)
	} else {
		errs = append(errs, err)
	}
	if page.Title == "" && page.Description == "" && page.Text == "" {
		return nil, errors.Join(append(errs, errors.New("no metadata found"))...)
	}
	return page, nil
}

// fetchUnnamed reads an ordinary page, or follows a short link to its post. Then the post is read from its
// own address, not from wherever the link's sender arranged to end up.
func (f *Fetcher) fetchUnnamed(ctx context.Context, link string) (*Page, error) {
	page := &Page{FinalURL: link}
	var errs []error
	body, end, err := f.follow(ctx, link)
	if post := followedTo(end); post != "" {
		if page, err := f.Fetch(ctx, post); err == nil {
			return page, nil
		}
		return &Page{FinalURL: post}, nil // knowing which post it is counts for something on its own
	}
	platform := DetectPlatform(link)
	if endpoint := f.oembedEndpoint(platform, link); endpoint != "" {
		if err := f.fetchOEmbed(ctx, endpoint, page); err != nil {
			errs = append(errs, err)
		}
	}
	if err == nil {
		page.FinalURL = end
		fromOEmbed := *page
		mergeHTML(page, body)
		dropSiteTalk(page, fromOEmbed, DetectPlatform(end))
	} else {
		errs = append(errs, err)
	}
	if page.Title == "" && page.Description == "" && page.Text == "" {
		return nil, errors.Join(append(errs, errors.New("no metadata found"))...)
	}
	return page, nil
}

// follow reads the page a link leads to and says where that was, even when the site won't show what's there.
// A login page is an error: its words aren't about the post.
func (f *Fetcher) follow(ctx context.Context, link string) (body, end string, err error) {
	body, end, err = f.get(ctx, link)
	if err == nil && isLoginPage(end) && !isLoginPage(link) {
		return "", end, errors.New("the site asked for a login")
	}
	return body, end, err
}

func (f *Fetcher) oembedEndpoint(platform, raw string) string {
	base := map[string]string{
		"tiktok":  "https://www.tiktok.com/oembed",
		"youtube": "https://www.youtube.com/oembed",
	}
	for k, v := range f.OEmbedBase {
		base[k] = v
	}
	b, ok := base[platform]
	if !ok {
		return ""
	}
	return b + "?format=json&url=" + url.QueryEscape(raw)
}

// get returns the body and the address it came from. The address is known even if the status is an error.
func (f *Fetcher) get(ctx context.Context, rawURL string) (string, string, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, rawURL, nil)
	if err != nil {
		return "", "", err
	}
	req.Header.Set("User-Agent", userAgent)
	req.Header.Set("Accept", "text/html,application/xhtml+xml;q=0.9,*/*;q=0.8")
	req.Header.Set("Accept-Language", "en-US,en;q=0.9")
	resp, err := f.Client.Do(req)
	if err != nil {
		return "", "", err
	}
	defer resp.Body.Close()
	if resp.StatusCode >= 400 {
		return "", resp.Request.URL.String(), fmt.Errorf("GET %s: status %d", rawURL, resp.StatusCode)
	}
	body, err := io.ReadAll(io.LimitReader(resp.Body, maxBody))
	if err != nil {
		return "", "", err
	}
	return string(body), resp.Request.URL.String(), nil
}

func (f *Fetcher) fetchOEmbed(ctx context.Context, endpoint string, page *Page) error {
	body, _, err := f.get(ctx, endpoint)
	if err != nil {
		return err
	}
	var o struct {
		Title        string `json:"title"`
		AuthorName   string `json:"author_name"`
		ProviderName string `json:"provider_name"`
		ThumbnailURL string `json:"thumbnail_url"`
	}
	if err := json.Unmarshal([]byte(body), &o); err != nil {
		return fmt.Errorf("oembed: %w", err)
	}
	page.Title, page.Description = o.Title, o.Title
	page.Author, page.SiteName, page.ImageURL = o.AuthorName, o.ProviderName, o.ThumbnailURL
	page.limit()
	return nil
}

var (
	reMeta     = regexp.MustCompile(`(?is)<meta\b[^>]*>`)
	reAttr     = regexp.MustCompile(`(?is)([a-zA-Z_:][-a-zA-Z0-9_:.]*)\s*=\s*(?:"([^"]*)"|'([^']*)')`)
	reTitle    = regexp.MustCompile(`(?is)<title[^>]*>(.*?)</title>`)
	reJSONLD   = regexp.MustCompile(`(?is)<script[^>]*application/ld\+json[^>]*>(.*?)</script>`)
	reStrip    = regexp.MustCompile(`(?is)<(script|style|noscript|svg|head)[^>]*>.*?</(script|style|noscript|svg|head)>`)
	reTag      = regexp.MustCompile(`(?s)<[^>]+>`)
	reSpace    = regexp.MustCompile(`[ \t\r\f\v]+`)
	reNewlines = regexp.MustCompile(`\n\s*\n+`)
)

// mergeHTML fills empty fields of page from an HTML document; longer descriptions win.
func mergeHTML(page *Page, doc string) {
	tags := map[string]string{}
	for _, tag := range reMeta.FindAllString(doc, -1) {
		attrs := map[string]string{}
		for _, m := range reAttr.FindAllStringSubmatch(tag, -1) {
			v := m[2]
			if v == "" {
				v = m[3]
			}
			attrs[strings.ToLower(m[1])] = v
		}
		key := attrs["property"]
		if key == "" {
			key = attrs["name"]
		}
		key = strings.ToLower(key)
		content := strings.TrimSpace(html.UnescapeString(attrs["content"]))
		if key != "" && content != "" {
			if _, seen := tags[key]; !seen {
				tags[key] = content
			}
		}
	}
	first := func(keys ...string) string {
		for _, k := range keys {
			if v := tags[k]; v != "" {
				return v
			}
		}
		return ""
	}
	if page.Title == "" {
		page.Title = first("og:title", "twitter:title")
		if page.Title == "" {
			if m := reTitle.FindStringSubmatch(doc); m != nil {
				page.Title = strings.TrimSpace(html.UnescapeString(m[1]))
			}
		}
	}
	if d := first("og:description", "twitter:description", "description"); len(d) > len(page.Description) {
		page.Description = d
	}
	if page.ImageURL == "" {
		page.ImageURL = first("og:image:secure_url", "og:image", "twitter:image")
	}
	if page.SiteName == "" {
		page.SiteName = first("og:site_name", "application-name")
	}
	if page.Author == "" {
		page.Author = first("author", "article:author")
	}
	for _, m := range reJSONLD.FindAllStringSubmatch(doc, -1) {
		block := strings.TrimSpace(m[1])
		if block != "" && len(page.JSONLD) < 4 {
			page.JSONLD = append(page.JSONLD, truncate(block, 200_000))
		}
	}
	page.Text = visibleText(doc)
	page.limit()
}

func visibleText(doc string) string {
	text := reStrip.ReplaceAllString(doc, " ")
	text = strings.NewReplacer("<br>", "\n", "<br/>", "\n", "<br />", "\n", "</p>", "\n", "</li>", "\n", "</h1>", "\n", "</h2>", "\n", "</h3>", "\n").Replace(text)
	text = html.UnescapeString(reTag.ReplaceAllString(text, " "))
	text = reSpace.ReplaceAllString(text, " ")
	text = reNewlines.ReplaceAllString(text, "\n")
	return truncate(strings.TrimSpace(text), maxText)
}

func truncate(s string, n int) string {
	if len(s) <= n {
		return s
	}
	// Cut on a rune boundary.
	for n > 0 && n < len(s) && (s[n]&0xC0) == 0x80 {
		n--
	}
	return s[:n]
}

// Kept in step with ShareMeKit's CaptionCleaner.
var (
	siteSlogans = []string{
		"share your videos with friends, family, and the world", "enjoy the videos and music you love",
		"create an account or log in to instagram", "welcome back to instagram",
		"tiktok - trends start here", "tiktok - make your day", "log in or sign up for an account on tiktok",
		"log in to tiktok", "discover recipes, home ideas, style inspiration",
		"from breaking news and entertainment to sports and politics", "log in to x to see",
	}
	genericTitles = map[string]bool{
		"instagram": true, "tiktok": true, "youtube": true, "- youtube": true, "tiktok - make your day": true,
		"watch this video": true, "pinterest": true, "x": true, "twitter": true, "reel": true, "video": true,
		"x. it’s what’s happening / x": true, "just a moment...": true, "access denied": true, "security check": true,
		"before you continue to youtube": true,
	}
	reLoginTitle = regexp.MustCompile(`(?i)^(?:log ?in(?:to)?|sign ?in|sign ?up)(?:$|\s*[•·|–-]|\s+(?:to|or|for|with|on|instagram|tiktok)\b)|[•·|–-]\s*(?:log ?in|sign ?in|sign ?up)(?: or (?:log ?in|sign ?up))?\s*$`)
)

func isSiteSlogan(s string) bool {
	s = strings.ToLower(strings.TrimSpace(s))
	for _, slogan := range siteSlogans {
		if strings.HasPrefix(s, slogan) {
			return true
		}
	}
	return false
}

func isGenericTitle(s string) bool {
	s = strings.ToLower(strings.TrimSpace(s))
	return genericTitles[s] || strings.HasPrefix(s, "create an account or log in") || strings.HasPrefix(s, "page not found") ||
		reLoginTitle.MatchString(s)
}

// dropSiteTalk puts back what was known before when the page only talked about the site itself. Without it
// a social site's slogan would be read, and cached for everyone, as if it were the caption.
func dropSiteTalk(page *Page, before Page, platform string) {
	if platform == "web" || platform == "text" {
		return
	}
	dropped := false
	if isSiteSlogan(page.Description) {
		page.Description, dropped = before.Description, true
	}
	if isGenericTitle(page.Title) {
		page.Title, dropped = before.Title, true
	}
	if dropped && page.Title == "" && page.Description == "" {
		page.ImageURL, page.Text = before.ImageURL, ""
	}
}
