package extract

import (
	"context"
	"encoding/json"
	"net"
	"strings"
	"testing"
	"time"
)

// Go 1.25 took seconds of CPU to encode a long non-Latin host name, before any timeout applied.
func TestLongLinksAreRefusedAtOnce(t *testing.T) {
	long := map[string]string{
		"host": "http://" + strings.Repeat("漢字", 10_000) + "/",
		"ours": "http://" + strings.Repeat("漢字", 90) + "/", // under the length for links, over it for names
		"path": "http://example.com/" + strings.Repeat("a", MaxURL),
	}
	for name, link := range long {
		start := time.Now()
		_, err := NewFetcher().Fetch(context.Background(), link)
		if err == nil || time.Since(start) > 50*time.Millisecond {
			t.Errorf("%s: %v after %v", name, err, time.Since(start))
		}
		if err != nil && len(err.Error()) > 200 {
			t.Errorf("%s: the error repeats the link", name)
		}
	}
}

func TestOddAddressesAreRefused(t *testing.T) {
	for _, ip := range []string{"168.63.129.16", "192.88.99.1", "::127.0.0.1", "::ffff:0:127.0.0.1", "fec0::1", "2001:db8::1", "4000::1", "::ffff:10.0.0.1"} {
		if refusePrivate("tcp", net.JoinHostPort(ip, "80"), nil) == nil {
			t.Errorf("%s allowed", ip)
		}
	}
	for _, ip := range []string{"93.184.215.14", "2606:2800:21f:cb07:6820:80da:af6b:8b2c", "2a00:1450:4001:82a::200e"} {
		if err := refusePrivate("tcp", net.JoinHostPort(ip, "443"), nil); err != nil {
			t.Errorf("%s: %v", ip, err)
		}
	}
}

// They have the names the app reads, and stay out of the answer while they're empty.
func TestDetailsForAnyInterest(t *testing.T) {
	latitude := 52.37
	item := ParsedItem{Details: ItemDetails{
		Places: []PlaceDetails{{Name: "Rijksmuseum", Latitude: &latitude}}, Facts: []string{"Shape: almond"}, List: []string{"Yarn"}, Steps: []string{"Knit"},
	}}
	raw, err := json.Marshal(item.limited().Details)
	if want := `{"places":[{"name":"Rijksmuseum","latitude":52.37}],"facts":["Shape: almond"],"list":["Yarn"],"steps":["Knit"]}`; err != nil || string(raw) != want {
		t.Errorf("%s %v", raw, err)
	}
	if raw, _ := json.Marshal(ParsedItem{}.limited().Details); string(raw) != "{}" {
		t.Errorf("%s", raw)
	}

	big := strings.Repeat("é", 20_000)
	var many ItemDetails
	for range 1_000 {
		many.Places = append(many.Places, PlaceDetails{Name: "x"})
		many.Facts, many.List, many.Steps = append(many.Facts, big), append(many.List, "x"), append(many.Steps, big)
	}
	d := ParsedItem{Details: many}.limited().Details
	if len(d.Places) != 50 || len(d.Facts) != 12 || len(d.Facts[0]) > maxField || len(d.List) != 200 || len(strings.Join(d.Steps, "")) > maxList {
		t.Errorf("%d places, %d facts, %d in the list, %d steps", len(d.Places), len(d.Facts), len(d.List), len(d.Steps))
	}
	for i := range many.Places {
		many.Places[i] = PlaceDetails{big, big, big, big, nil, nil}
	}
	if raw, _ := json.Marshal(ParsedItem{Details: many}.limited()); len(raw) > 64<<10 {
		t.Errorf("%d bytes", len(raw))
	}
}
