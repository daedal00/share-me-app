// Package extract turns a shared link or caption into a categorized, structured item.
package extract

// Category values match ShareMeKit.ItemCategory.
const (
	CategoryRecipe  = "recipe"
	CategoryPlace   = "place"
	CategoryProduct = "product"
	CategoryTrip    = "trip"
	CategoryIdea    = "idea"
)

// ValidCategory reports whether c is one of the known categories.
func ValidCategory(c string) bool {
	switch c {
	case CategoryRecipe, CategoryPlace, CategoryProduct, CategoryTrip, CategoryIdea:
		return true
	}
	return false
}

// Input is what the app sends: a link, the text that came with the share, or both.
type Input struct {
	URL      string `json:"url,omitempty"`
	Text     string `json:"text,omitempty"`
	Category string `json:"category,omitempty"` // optional user override
}

// The types below mirror ShareMeKit's Codable models exactly, so the app decodes
// the response with the same JSONDecoder it uses for on-device results.
// Arrays the Swift side declares non-optional are always emitted (never null).

type RecipeDetails struct {
	Servings    string   `json:"servings,omitempty"`
	TotalTime   string   `json:"totalTime,omitempty"`
	Ingredients []string `json:"ingredients"`
	Steps       []string `json:"steps"`
}

type PlaceDetails struct {
	Name      string   `json:"name,omitempty"`
	Address   string   `json:"address,omitempty"`
	City      string   `json:"city,omitempty"`
	Kind      string   `json:"kind,omitempty"`
	Latitude  *float64 `json:"latitude,omitempty"`
	Longitude *float64 `json:"longitude,omitempty"`
}

type ProductDetails struct {
	Price string `json:"price,omitempty"`
	Store string `json:"store,omitempty"`
	Brand string `json:"brand,omitempty"`
}

type TripDetails struct {
	Stops        []string `json:"stops"`
	DurationDays *int     `json:"durationDays,omitempty"`
}

type ItemDetails struct {
	Recipe  *RecipeDetails  `json:"recipe,omitempty"`
	Place   *PlaceDetails   `json:"place,omitempty"`
	Product *ProductDetails `json:"product,omitempty"`
	Trip    *TripDetails    `json:"trip,omitempty"`
	// For any category. Nothing here fills them yet.
	Places []PlaceDetails `json:"places,omitempty"`
	Facts  []string       `json:"facts,omitempty"`
	List   []string       `json:"list,omitempty"`
	Steps  []string       `json:"steps,omitempty"`
}

// ParsedItem is the response body of POST /v1/extract.
type ParsedItem struct {
	Category  string      `json:"category"`
	Title     string      `json:"title"`
	Summary   string      `json:"summary,omitempty"`
	ImageURL  string      `json:"imageURL,omitempty"`
	Author    string      `json:"author,omitempty"`
	Platform  string      `json:"platform"`
	SourceURL string      `json:"sourceURL,omitempty"`
	RawText   string      `json:"rawText"`
	Details   ItemDetails `json:"details"`
}
