package extract

import (
	"net/url"
	"regexp"
	"sort"
	"strings"
)

var (
	// Whole paths only: anyone can write a page at an address that merely starts like a post, or carries
	// a post's id somewhere else, and its words must never be taken for that post's.
	reInstagram = regexp.MustCompile(`^/(?:[\w.]+/)?(p|reel|reels|tv)/([\w-]+)(?:/embed(?:/captioned)?)?/?$`)
	// Followed short links sometimes come back without the name: /@/video/123.
	reTikTok  = regexp.MustCompile(`^/(?:@([\w.-]*)/|share/)?(video|photo|v)/([0-9]+)(?:\.html)?/?$`)
	reYouTube = regexp.MustCompile(`^/(shorts|embed|live)/([\w-]+)/?$`)
	reVideoID = regexp.MustCompile(`^[\w-]+$`)
	reTweet   = regexp.MustCompile(`^/(\w+)/status/([0-9]+)(?:/(?:photo|video)/[0-9]+)?/?$`)
	rePin     = regexp.MustCompile(`^/pin/(?:[^/]*--)?([0-9]+)(?:/sent)?/?$`)
	reLogin   = regexp.MustCompile(`(?i)^/(?:accounts/|i/flow/|auth/)?(?:log-?in|sign-?in|sign-?up)(?:[/.]|$)`)
)

var trackingParams = map[string]bool{
	"igsh": true, "igshid": true, "si": true, "fbclid": true, "gclid": true, "_r": true, "_t": true,
	"is_from_webapp": true, "sender_device": true, "share_app_id": true, "feature": true, "ref": true,
}

// CanonicalKey names the post a link points at, so every share of the same reel maps to one
// cache entry whoever shared it and however the link was decorated. It mirrors
// ShareMeKit.PostIdentity. Returns "" if raw isn't a web link.
func CanonicalKey(raw string) string {
	u, err := url.Parse(strings.TrimSpace(raw))
	if err != nil || u.Host == "" || (u.Scheme != "http" && u.Scheme != "https") {
		return ""
	}
	if id, _ := post(u); id != "" {
		return id
	}

	// Anything else: host + path + the query parameters that aren't tracking.
	kept := cleanQuery(u)
	host := strings.TrimPrefix(strings.ToLower(u.Host), "www.")
	key := "web:" + host + strings.TrimSuffix(u.EscapedPath(), "/")
	if kept != "" {
		key += "?" + kept
	}
	return key
}

// post reads which post an address is for: its id, and its address written out afresh from the id. Pages are
// read from that one, never from the link as it was sent. Both are empty if the path isn't exactly a post's.
func post(u *url.URL) (id, address string) {
	switch DetectPlatform(u.String()) {
	case "instagram":
		// The code in /share/reel/… belongs to the share, not the post. Only following it tells which post.
		if m := reInstagram.FindStringSubmatch(u.Path); m != nil && !strings.HasPrefix(u.Path, "/share/") {
			return "instagram:" + m[2], "https://www.instagram.com/" + strings.Replace(m[1], "reels", "reel", 1) + "/" + m[2] + "/"
		}
	case "tiktok":
		// The name is only there because TikTok's addresses have one. The number decides which post it is.
		if m := reTikTok.FindStringSubmatch(u.Path); m != nil {
			return "tiktok:" + m[3], "https://www.tiktok.com/@" + m[1] + "/" + strings.Replace(m[2]+"/", "v/", "video/", 1) + m[3]
		}
	case "youtube":
		video, kind := "", ""
		if strings.EqualFold(u.Hostname(), "youtu.be") {
			video = strings.Trim(u.Path, "/")
		} else if strings.TrimSuffix(u.Path, "/") == "/watch" {
			video = u.Query().Get("v")
		} else if m := reYouTube.FindStringSubmatch(u.Path); m != nil {
			kind, video = m[1], m[2]
		}
		if !reVideoID.MatchString(video) {
			return "", ""
		}
		if kind == "shorts" {
			return "youtube:" + video, "https://www.youtube.com/shorts/" + video
		}
		return "youtube:" + video, "https://www.youtube.com/watch?v=" + video
	case "x":
		if m := reTweet.FindStringSubmatch(u.Path); m != nil {
			return "x:" + m[2], "https://x.com/" + m[1] + "/status/" + m[2]
		}
	case "pinterest":
		if m := rePin.FindStringSubmatch(u.Path); m != nil {
			return "pinterest:" + m[1], "https://www.pinterest.com/pin/" + m[1] + "/"
		}
	}
	return "", ""
}

// cleanQuery is the query without tracking, in a fixed order.
func cleanQuery(u *url.URL) string {
	var kept []string
	for k, vs := range u.Query() {
		if lk := strings.ToLower(k); trackingParams[lk] || strings.HasPrefix(lk, "utm_") {
			continue
		}
		for _, v := range vs {
			kept = append(kept, url.QueryEscape(k)+"="+url.QueryEscape(v))
		}
	}
	sort.Strings(kept)
	return strings.Join(kept, "&")
}

// readable is the address to read for a link: exactly what its key names and nothing more. A page can echo
// a parameter the key leaves out, so sending one would let a link's sender write into the shared answer.
func readable(raw string) string {
	if post := postURL(raw); post != "" {
		return post
	}
	u, err := url.Parse(strings.TrimSpace(raw))
	if err != nil {
		return raw
	}
	u.RawQuery, u.Fragment, u.RawFragment = cleanQuery(u), "", ""
	return u.String()
}

// namesPost is false for links that have to be followed first, like vm.tiktok.com/… or instagram.com/share/….
func namesPost(raw string) bool { return postURL(raw) != "" }

// postURL is a post's own address, without anything that says who shared it, or "" if raw doesn't name a post.
func postURL(raw string) string {
	u, err := url.Parse(strings.TrimSpace(raw))
	if err != nil || (u.Scheme != "http" && u.Scheme != "https") {
		return ""
	}
	_, address := post(u)
	return address
}

// followedTo names the post a link led to, given the address it ended at. A site that wants a login first
// still says which post it was asked for. That names the post; it doesn't get past the login.
func followedTo(end string) string {
	if post := postURL(end); post != "" {
		return post
	}
	u, err := url.Parse(end)
	if err != nil || !isLoginPage(end) {
		return ""
	}
	for _, name := range []string{"next", "redirect_url", "redirect_after_login", "continue"} {
		next := u.Query().Get(name)
		if next == "" {
			continue
		}
		// Only the same site's own login page is believed.
		if target, err := u.Parse(next); err == nil && DetectPlatform(target.String()) == DetectPlatform(end) {
			return postURL(target.String())
		}
	}
	return ""
}

func isLoginPage(raw string) bool {
	u, err := url.Parse(raw)
	return err == nil && (reLogin.MatchString(u.Path) || strings.HasPrefix(strings.ToLower(u.Host), "consent."))
}
