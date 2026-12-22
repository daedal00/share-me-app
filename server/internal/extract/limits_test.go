package extract

import (
	"context"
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
