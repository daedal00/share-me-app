package extract

import (
	"bytes"
	"context"
	"errors"
	"log/slog"
	"strings"
	"testing"
	"time"
)

type fullCache struct{ *memCache }

func (fullCache) Put(string, any, time.Duration) error { return errors.New("no space left on device") }

// A result that can't be kept is paid for again by the next person who asks, so it has to be said.
func TestAResultThatIsNotKeptIsLogged(t *testing.T) {
	var out bytes.Buffer
	before := slog.Default()
	slog.SetDefault(slog.New(slog.NewTextHandler(&out, nil)))
	defer slog.SetDefault(before)

	page := &Page{Description: strings.Repeat("invented words ", 10)}
	for name, service := range map[string]*Service{
		"from the page": NewService(stubFetcher{page}, &stubModel{}, fullCache{newMem()}, 1),
		"from the text": NewService(nil, &stubModel{}, fullCache{newMem()}, 1),
	} {
		out.Reset()
		in := Input{URL: "https://www.tiktok.com/@someone/video/1234567890", Text: "An invented caption, long enough to read."}
		if _, _, err := service.Extract(context.Background(), in, nil); err != nil {
			t.Fatal(name, err)
		}
		if !strings.Contains(out.String(), "no space left on device") {
			t.Errorf("%s: nothing was logged", name)
		}
		if strings.Contains(out.String(), "tiktok") || strings.Contains(out.String(), "caption") {
			t.Errorf("%s: the log has the link or the text: %s", name, out.String())
		}
	}
}
