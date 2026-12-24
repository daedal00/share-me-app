package extract

import "strings"

// The most kept of anything a page, a caller or the model sends, in bytes. A page can be 2 MB, and what's taken
// from it is stored for everyone and put in a prompt we pay for.
const (
	// MaxURL is the longest link accepted.
	MaxURL  = 2000
	maxHost = 260 // DNS allows 253, plus a port

	maxCaption   = 20_000 // text sent with a share
	maxPageTitle = 3_000  // social sites put the caption here
	maxPageDesc  = 12_000
	maxTitle     = 300
	maxSummary   = 1_000
	maxField     = 300
	maxListItems = 200
	maxList      = 12_000 // all of a list's lines together
	maxPlaces    = 50
	maxFacts     = 12
)

// limit cuts everything taken from a page to size.
func (p *Page) limit() {
	p.Title = clip(p.Title, maxPageTitle)
	p.Description = clip(p.Description, maxPageDesc)
	p.Text = clip(p.Text, maxText)
	p.Author, p.SiteName = clip(p.Author, maxField), clip(p.SiteName, maxField)
	if len(p.ImageURL) > MaxURL { // half a link is no use
		p.ImageURL = ""
	}
}

// limited is the item cut to a size that's fine to store.
func (item ParsedItem) limited() ParsedItem {
	item.Title, item.Summary = clip(item.Title, maxTitle), clip(item.Summary, maxSummary)
	item.Author = clip(item.Author, maxField)
	item.RawText = clip(item.RawText, maxCaption+maxPageDesc)
	if r := item.Details.Recipe; r != nil {
		r.Servings, r.TotalTime = clip(r.Servings, maxField), clip(r.TotalTime, maxField)
		r.Ingredients, r.Steps = clipList(r.Ingredients), clipList(r.Steps)
	}
	if p := item.Details.Place; p != nil {
		*p = p.limited()
	}
	item.Details.Places = clipPlaces(item.Details.Places)
	facts := item.Details.Facts
	item.Details.Facts = nil
	for _, fact := range facts[:min(len(facts), maxFacts)] {
		item.Details.Facts = append(item.Details.Facts, clip(fact, maxField))
	}
	item.Details.List, item.Details.Steps = clipList(item.Details.List), clipList(item.Details.Steps)
	if p := item.Details.Product; p != nil {
		p.Price, p.Store, p.Brand = clip(p.Price, maxField), clip(p.Store, maxField), clip(p.Brand, maxField)
	}
	if t := item.Details.Trip; t != nil {
		t.Stops = clipList(t.Stops)
		if t.DurationDays != nil && *t.DurationDays > 366 {
			t.DurationDays = nil
		}
	}
	return item
}

func (p PlaceDetails) limited() PlaceDetails {
	p.Name, p.Address, p.City, p.Kind = clip(p.Name, maxField), clip(p.Address, maxField), clip(p.City, maxField), clip(p.Kind, maxField)
	return p
}

func clipPlaces(places []PlaceDetails) (out []PlaceDetails) {
	left := maxList
	for _, p := range places[:min(len(places), maxPlaces)] {
		p = p.limited()
		if left -= len(p.Name) + len(p.Address) + len(p.City) + len(p.Kind); left < 0 {
			break
		}
		out = append(out, p)
	}
	return out
}

func clip(s string, n int) string { return strings.ToValidUTF8(truncate(s, n), "") }

func clipList(list []string) []string {
	out, left := []string{}, maxList
	for _, s := range list {
		if len(out) == maxListItems || left <= 0 {
			break
		}
		s = clip(s, left)
		left -= len(s)
		out = append(out, s)
	}
	return out
}
