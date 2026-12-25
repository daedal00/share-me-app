package extract

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"log/slog"
	"net/url"
	"strings"
	"time"

	"golang.org/x/sync/singleflight"
)

// PageFetcher and Model are the service's two dependencies, swappable in tests.
type PageFetcher interface {
	Fetch(ctx context.Context, rawURL string) (*Page, error)
}

type Model interface {
	Extract(ctx context.Context, in Input, page *Page) (*Extraction, error)
}

// Cache stores shared results. Implemented by store.Store.
type Cache interface {
	Get(key string, out any) bool
	Put(key string, value any, ttl time.Duration) error
}

// Budget is asked before every model call. A cached or rule-based answer never touches it.
type Budget interface {
	// Reserve takes one model call from the caller's allowance, or returns ErrBudget.
	// refund is told why a call failed and gives back what that failure can't have cost: see ErrNotBilled.
	Reserve() (refund func(cause error), err error)
}

// Source says how an answer was produced, cheapest first.
type Source string

const (
	SourceCache Source = "cache" // someone already shared this post
	SourceRules Source = "rules" // the page publishes structured data
	SourceModel Source = "model" // Claude read it
)

var (
	// ErrEmptyInput means neither a URL nor text was given.
	ErrEmptyInput = errors.New("url or text is required")
	// ErrBadLink means the link is longer than any real one.
	ErrBadLink = errors.New("link is too long")
	// ErrNothingToRead means there is too little text for a model to add anything, so none was called.
	ErrNothingToRead = errors.New("nothing to read in this post")
	// ErrBudget means the caller (or the whole server) is out of model calls for now.
	ErrBudget = errors.New("allowance used up")
	// ErrBusy means every slot for a model call stayed taken, so none was made or charged.
	ErrBusy = errors.New("too many posts are being read")
	// ErrNoModel means the server has no model to read with.
	ErrNoModel = errors.New("this server can't read with AI")
	// ErrNotBilled marks a model call that certainly cost nothing: it never arrived, or was turned away.
	ErrNotBilled = errors.New("model call not billed")
	// ErrOurFailure marks a call that failed through no doing of the caller's but may have been billed.
	// Every other failure can be brought about on purpose, for example by asking for an endless answer.
	ErrOurFailure = errors.New("model call failed")
)

const (
	minMaterial = 40 // characters; below this a caption has nothing to extract
	modelTime   = 60 * time.Second
	queueTime   = 15 * time.Second // of modelTime, so a call that starts has time to finish
	keyVersion  = "1"              // bump when the extraction schema or prompt changes meaningfully
	textTTL     = 7 * 24 * time.Hour
	aliasTTL    = 30 * 24 * time.Hour
)

// Service answers from the cheapest source that can: shared cache, then the page's own structured
// data, then Claude. A post the server can read costs at most one model call across all users.
//
// When a site won't show the server a post, all there is to read is the text a phone sent. That text can't
// answer for anyone else: it may be private (a pasted note), and it may be false (anyone can claim any
// caption for any link), and the server has no way to check. So its answer is kept under a fingerprint of
// the post and the exact text together, and only someone who sends both gets it. They learn nothing they
// didn't already have, a false caption reaches only those who sent the same one, and a viral post whose
// caption reaches every phone alike still costs one call. The text itself isn't stored, though the answer
// naturally repeats parts of it, so it's kept for a week rather than a month. Text without a link is most
// likely someone's own, and nothing about it is stored.
type Service struct {
	Fetcher PageFetcher
	Model   Model
	Cache   Cache

	flight singleflight.Group
	sem    chan struct{}
}

func NewService(fetcher PageFetcher, model Model, cache Cache, concurrency int) *Service {
	return &Service{Fetcher: fetcher, Model: model, Cache: cache, sem: make(chan struct{}, max(concurrency, 1))}
}

type result struct {
	item   ParsedItem
	source Source
}

func (s *Service) Extract(ctx context.Context, in Input, budget Budget) (*ParsedItem, Source, error) {
	in.URL = strings.TrimSpace(in.URL)
	in.Text = clip(strings.TrimSpace(in.Text), maxCaption)
	if in.URL == "" && in.Text == "" {
		return nil, "", ErrEmptyInput
	}
	if len(in.URL) > MaxURL {
		return nil, "", ErrBadLink
	}
	link := readable(in.URL) // can be longer: it's written out with escapes
	if u, err := url.Parse(link); len(link) > MaxURL || (err == nil && len(u.Host) > maxHost) {
		return nil, "", ErrBadLink
	}
	canonical := CanonicalKey(link)
	if canonical == "" {
		r, err := s.private(ctx, in, nil, budget)
		return finish(r, in, err)
	}
	if !namesPost(link) && s.Cache != nil {
		// Where the server itself was led when someone last followed this link.
		var post string
		if s.Cache.Get(aliasKey(canonical), &post) && namesPost(post) {
			link, canonical = post, CanonicalKey(post)
		}
	}

	var page *Page // already read, if following the link brought it along
	for {
		key := keyVersion + "|" + in.Category + "|" + canonical
		var r result
		if s.Cache != nil && s.Cache.Get(key, &r.item) {
			r.source = SourceCache
			return finish(r, in, nil)
		}
		if item, ok := s.recall(textKey(in, canonical), in); ok {
			return finish(result{item: item, source: SourceCache}, in, nil)
		}
		// Many people sharing the same viral reel at once wait for one answer.
		known := page
		res, led, err := s.once(ctx, key, func(work context.Context) (result, error) {
			return s.shared(work, Input{URL: link, Text: in.Text, Category: in.Category}, known, key, budget)
		})
		var thin thinPage
		var moved movedLink
		switch {
		case errors.As(err, &moved):
			link, canonical, page = moved.page.FinalURL, CanonicalKey(moved.page.FinalURL), moved.page
			continue
		case errors.As(err, &thin):
			if size := material(Input{URL: link}, thin.page); !led && size >= minMaterial && size >= len(in.Text) {
				continue // too little next to what the caller we waited on had, but not next to ours
			}
			// The page said too little. What this person's share sheet sent may say more.
			r, err := s.fromText(ctx, Input{URL: link, Text: in.Text, Category: in.Category}, thin.page, canonical, budget)
			return finish(r, in, err)
		case !led && errors.Is(err, ErrBudget):
			continue // the caller we waited on was out of allowance; we may not be
		}
		return finish(res, in, err)
	}
}

// once runs work for the first caller with a key while others with the same key wait for its answer.
// led says whether this caller was the one who ran it.
func (s *Service) once(ctx context.Context, key string, work func(context.Context) (result, error)) (r result, led bool, err error) {
	ran := false // not the named result: giving up below must not race with the work
	ch := s.flight.DoChan(key, func() (any, error) {
		ran = true
		ctx, cancel := context.WithTimeout(context.WithoutCancel(ctx), modelTime)
		defer cancel()
		return work(ctx)
	})
	select {
	case <-ctx.Done():
		return result{}, false, ctx.Err()
	case res := <-ch:
		if res.Err != nil {
			return result{}, ran, res.Err
		}
		return res.Val.(result), ran, nil
	}
}

func finish(r result, in Input, err error) (*ParsedItem, Source, error) {
	if err != nil {
		return nil, "", err
	}
	// Links can carry the sharer's own tracking token: return the caller's link, not the first one seen.
	r.item.SourceURL = in.URL
	return &r.item, r.source, nil
}

// thinPage reports that a page had too little on it to answer from.
type thinPage struct{ page *Page }

func (thinPage) Error() string { return "page has too little text" }

// movedLink reports that a link led to a post, whose own address is page.FinalURL.
type movedLink struct{ page *Page }

func (movedLink) Error() string { return "link leads to a post" }

// shared answers from the public page alone, so the result can be reused for everyone.
func (s *Service) shared(ctx context.Context, in Input, page *Page, key string, budget Budget) (result, error) {
	if page == nil && s.Fetcher != nil {
		page, _ = s.Fetcher.Fetch(ctx, in.URL)
	}
	if page != nil && !namesPost(in.URL) && namesPost(page.FinalURL) {
		if s.Cache != nil {
			s.keep(aliasKey(CanonicalKey(in.URL)), page.FinalURL, aliasTTL)
		}
		return result{}, movedLink{page}
	}
	// The answer is stored for the post the page was really read from, or not at all.
	if page != nil && page.FinalURL != "" && namesPost(in.URL) && CanonicalKey(page.FinalURL) != CanonicalKey(in.URL) {
		page = nil
	}
	public := Input{URL: in.URL, Category: in.Category}
	if ex := FromStructuredData(page, in.Category); ex != nil {
		r := result{item: Build(public, page, ex), source: SourceRules}
		s.remember(key, r.item)
		return r, nil
	}
	if size := material(public, page); size < minMaterial || size < len(in.Text) {
		return result{}, thinPage{page}
	}
	ex, err := s.ask(ctx, public, page, budget)
	if err != nil {
		return result{}, err
	}
	r := result{item: Build(public, page, ex), source: SourceModel}
	s.remember(key, r.item)
	return r, nil
}

// fromText answers using the text that came with one share, and keeps the answer for that text alone.
func (s *Service) fromText(ctx context.Context, in Input, page *Page, canonical string, budget Budget) (result, error) {
	key := textKey(in, canonical)
	if key == "" {
		return s.private(ctx, in, page, budget)
	}
	for {
		if item, ok := s.recall(key, in); ok {
			return result{item: item, source: SourceCache}, nil
		}
		r, led, err := s.once(ctx, key, func(work context.Context) (result, error) {
			r, err := s.private(work, in, page, budget)
			if err == nil && s.Cache != nil {
				kept := r.item
				kept.SourceURL, kept.RawText = "", ""
				s.keep(key, kept, min(textTTL, ttl(kept)))
			}
			return r, err
		})
		if !led && errors.Is(err, ErrBudget) {
			continue
		}
		return r, err
	}
}

// recall finds an answer made from exactly this text about this post.
func (s *Service) recall(key string, in Input) (ParsedItem, bool) {
	var item ParsedItem
	if key == "" || s.Cache == nil || !s.Cache.Get(key, &item) {
		return ParsedItem{}, false
	}
	item.RawText = in.Text // theirs, word for word, so there was no need to keep it
	return item, true
}

// textKey fingerprints a post and a text together. It's empty if there's no text.
func textKey(in Input, canonical string) string {
	if in.Text == "" {
		return ""
	}
	// Quoting keeps the parts apart, so no text can pass for another post's.
	sum := sha256.Sum256(fmt.Appendf(nil, "%q %q %q", in.Category, canonical, in.Text))
	return keyVersion + "|text|" + hex.EncodeToString(sum[:])
}

func aliasKey(canonical string) string { return keyVersion + "|alias|" + canonical }

// private answers using text that came from one person's share. Nothing is stored here.
func (s *Service) private(ctx context.Context, in Input, page *Page, budget Budget) (result, error) {
	if len(in.Text)+material(in, page) < minMaterial {
		return result{}, ErrNothingToRead
	}
	ex, err := s.ask(ctx, in, page, budget)
	if err != nil {
		return result{}, err
	}
	return result{item: Build(in, page, ex), source: SourceModel}, nil
}

func (s *Service) ask(ctx context.Context, in Input, page *Page, budget Budget) (*Extraction, error) {
	if s.Model == nil {
		return nil, ErrNoModel
	}
	wait := time.NewTimer(queueTime)
	defer wait.Stop()
	select {
	case s.sem <- struct{}{}:
		defer func() { <-s.sem }()
	case <-wait.C:
		return nil, ErrBusy
	case <-ctx.Done():
		return nil, ctx.Err()
	}
	refund := func(error) {}
	if budget != nil {
		var err error
		if refund, err = budget.Reserve(); err != nil {
			return nil, err
		}
	}
	ex, err := s.Model.Extract(ctx, in, page)
	if err != nil {
		refund(err)
		return nil, err
	}
	return ex, nil
}

func (s *Service) remember(key string, item ParsedItem) {
	item.SourceURL = ""
	s.keep(key, item, ttl(item))
}

// keep stores something for next time. The answer stands if it can't, but a full disk or cache mustn't go
// unnoticed: every repeat is then paid for again. The key is left out of the log, as it names the post.
func (s *Service) keep(key string, value any, life time.Duration) {
	if s.Cache == nil {
		return
	}
	if err := s.Cache.Put(key, value, life); err != nil {
		slog.Warn("result not kept", "err", err)
	}
}

func ttl(item ParsedItem) time.Duration {
	if item.Category == CategoryProduct {
		return 24 * time.Hour // prices move
	}
	return 30 * 24 * time.Hour
}

// material is how much a page gives the model to read. Social pages' body text is boilerplate.
func material(in Input, page *Page) int {
	if page == nil {
		return 0
	}
	n := len(page.Description)
	if DetectPlatform(in.URL) == "web" {
		n = max(n, len(page.Text))
	}
	return n
}

// Build combines the model's extraction with metadata the model doesn't see (images, author).
func Build(in Input, page *Page, ex *Extraction) ParsedItem {
	category := ex.Category
	if ValidCategory(in.Category) {
		category = in.Category
	}
	if !ValidCategory(category) {
		category = CategoryIdea
	}
	item := ParsedItem{
		Category:  category,
		Title:     strings.TrimSpace(ex.Title),
		Summary:   strings.TrimSpace(ex.Summary),
		Platform:  DetectPlatform(in.URL),
		SourceURL: in.URL,
		RawText:   rawText(in, page),
	}
	if page != nil {
		if strings.HasPrefix(page.ImageURL, "https://") {
			item.ImageURL = page.ImageURL
		}
		item.Author = page.Author
		if item.Author != "" && item.Platform != "web" && !strings.HasPrefix(item.Author, "@") && !strings.Contains(item.Author, " ") {
			item.Author = "@" + item.Author
		}
	}
	if item.Title == "" {
		item.Title = fallbackTitle(page, in)
	}

	switch category {
	case CategoryRecipe:
		item.Details.Recipe = &RecipeDetails{
			Servings: ex.Recipe.Servings, TotalTime: ex.Recipe.TotalTime,
			Ingredients: nonNil(ex.Recipe.Ingredients), Steps: nonNil(ex.Recipe.Steps),
		}
	case CategoryPlace:
		item.Details.Place = &PlaceDetails{Name: ex.Place.Name, Address: ex.Place.Address, City: ex.Place.City, Kind: ex.Place.Kind}
	case CategoryProduct:
		item.Details.Product = &ProductDetails{Price: ex.Product.Price, Store: ex.Product.Store, Brand: ex.Product.Brand}
	case CategoryTrip:
		trip := &TripDetails{Stops: nonNil(ex.Trip.Stops)}
		if ex.Trip.DurationDays > 0 {
			days := ex.Trip.DurationDays
			trip.DurationDays = &days
		}
		item.Details.Trip = trip
	}
	return item.limited()
}

func rawText(in Input, page *Page) string {
	parts := []string{}
	if in.Text != "" {
		parts = append(parts, in.Text)
	}
	if page != nil && page.Description != "" && !strings.Contains(in.Text, page.Description) {
		parts = append(parts, page.Description)
	}
	return strings.Join(parts, "\n\n")
}

func fallbackTitle(page *Page, in Input) string {
	if page != nil && page.Title != "" {
		return truncate(page.Title, 80)
	}
	if in.Text != "" {
		return truncate(in.Text, 60)
	}
	return "Saved link"
}

func nonNil(s []string) []string {
	out := make([]string, 0, len(s))
	for _, v := range s {
		if v = strings.TrimSpace(v); v != "" {
			out = append(out, v)
		}
	}
	return out
}
