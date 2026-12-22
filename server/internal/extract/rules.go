package extract

import (
	"encoding/json"
	"fmt"
	"html"
	"regexp"
	"strconv"
	"strings"
)

// FromStructuredData reads schema.org JSON-LD directly. Recipe sites and shops publish exactly the
// fields we need, so these pages never cost a model call. It returns nil unless the result is
// complete enough to stand on its own.
func FromStructuredData(page *Page, wanted string) *Extraction {
	if page == nil {
		return nil
	}
	var found *Extraction
	for _, block := range page.JSONLD {
		var v any
		if json.Unmarshal([]byte(block), &v) != nil {
			continue
		}
		walkLD(v, 0, func(node map[string]any) bool {
			var ex *Extraction
			switch {
			case hasType(node, "Recipe"):
				ex = ldRecipe(node)
			case hasType(node, "Product"):
				ex = ldProduct(node, page)
			case hasType(node, "Restaurant", "CafeOrCoffeeShop", "BarOrPub", "Bakery", "FoodEstablishment"):
				ex = ldPlace(node)
			}
			if ex != nil && (wanted == "" || wanted == ex.Category) {
				found = ex
				return true
			}
			return false
		})
		if found != nil {
			return found
		}
	}
	return nil
}

// walkLD visits every object, including those nested in @graph, until visit returns true.
func walkLD(v any, depth int, visit func(map[string]any) bool) bool {
	if depth > 6 {
		return false
	}
	switch t := v.(type) {
	case []any:
		for _, e := range t {
			if walkLD(e, depth+1, visit) {
				return true
			}
		}
	case map[string]any:
		if visit(t) {
			return true
		}
		for _, k := range []string{"@graph", "mainEntity", "mainEntityOfPage", "itemListElement"} {
			if walkLD(t[k], depth+1, visit) {
				return true
			}
		}
	}
	return false
}

func hasType(node map[string]any, names ...string) bool {
	for _, t := range stringList(node["@type"]) {
		for _, n := range names {
			if t == n {
				return true
			}
		}
	}
	return false
}

func ldRecipe(n map[string]any) *Extraction {
	ex := &Extraction{Category: CategoryRecipe, Title: text(n["name"]), Summary: truncate(text(n["description"]), 300)}
	ex.Recipe.Ingredients = nonNil(cleanAll(stringList(n["recipeIngredient"])))
	ex.Recipe.Steps = nonNil(ldSteps(n["recipeInstructions"], 0))
	ex.Recipe.Servings = ldYield(n["recipeYield"])
	ex.Recipe.TotalTime = ldDuration(text(n["totalTime"]))
	if ex.Title == "" || len(ex.Recipe.Ingredients) < 2 || len(ex.Recipe.Steps) < 1 {
		return nil
	}
	return ex
}

func ldSteps(v any, depth int) []string {
	if depth > 4 {
		return nil
	}
	switch t := v.(type) {
	case string:
		var out []string
		for _, line := range strings.Split(reBlockTag.ReplaceAllString(t, "\n"), "\n") {
			if line = clean(line); line != "" {
				out = append(out, line)
			}
		}
		return out
	case []any:
		var out []string
		for _, e := range t {
			out = append(out, ldSteps(e, depth+1)...)
		}
		return out
	case map[string]any:
		if inner, ok := t["itemListElement"]; ok {
			return ldSteps(inner, depth+1)
		}
		if s := text(t["text"]); s != "" {
			return []string{s}
		}
		if s := text(t["name"]); s != "" {
			return []string{s}
		}
	}
	return nil
}

func ldYield(v any) string {
	best := ""
	for _, s := range stringList(v) {
		if s = clean(s); len(s) > len(best) {
			best = s
		}
	}
	if _, err := strconv.Atoi(best); err == nil {
		if best == "1" {
			return "1 serving"
		}
		return best + " servings"
	}
	return best
}

func ldProduct(n map[string]any, page *Page) *Extraction {
	ex := &Extraction{Category: CategoryProduct, Title: text(n["name"]), Summary: truncate(text(n["description"]), 300)}
	ex.Product.Brand = nameOf(n["brand"])
	ex.Product.Store = page.SiteName
	offers := []any{n["offers"]}
	if list, ok := n["offers"].([]any); ok {
		offers = list
	}
	for _, o := range offers {
		offer, ok := o.(map[string]any)
		if !ok {
			continue
		}
		amount := text(offer["price"])
		if amount == "" {
			amount = text(offer["lowPrice"])
		}
		if ex.Product.Price = money(amount, text(offer["priceCurrency"])); ex.Product.Price != "" {
			break
		}
	}
	if ex.Title == "" || ex.Product.Price == "" {
		return nil
	}
	return ex
}

func ldPlace(n map[string]any) *Extraction {
	ex := &Extraction{Category: CategoryPlace, Title: text(n["name"]), Summary: truncate(text(n["description"]), 300)}
	ex.Place.Name = ex.Title
	ex.Place.Kind = "Restaurant"
	if hasType(n, "CafeOrCoffeeShop") {
		ex.Place.Kind = "Café"
	} else if hasType(n, "BarOrPub") {
		ex.Place.Kind = "Bar"
	} else if hasType(n, "Bakery") {
		ex.Place.Kind = "Bakery"
	}
	if addr, ok := n["address"].(map[string]any); ok {
		ex.Place.Address = text(addr["streetAddress"])
		ex.Place.City = text(addr["addressLocality"])
	} else {
		ex.Place.Address = text(n["address"])
	}
	if ex.Title == "" || ex.Place.Address == "" {
		return nil
	}
	return ex
}

func money(amount, currency string) string {
	if amount == "" {
		return ""
	}
	if _, err := strconv.ParseFloat(strings.ReplaceAll(amount, ",", ""), 64); err != nil {
		return "" // not a plain number: leave it to the model
	}
	switch strings.ToUpper(currency) {
	case "USD":
		return "$" + amount
	case "EUR":
		return "€" + amount
	case "GBP":
		return "£" + amount
	case "":
		return ""
	}
	return amount + " " + strings.ToUpper(currency)
}

var (
	reDuration = regexp.MustCompile(`^P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:[\d.]+S)?)?$`)
	reBlockTag = regexp.MustCompile(`(?i)<br\s*/?>|</p>|</li>`)
	reAnyTag   = regexp.MustCompile(`<[^>]+>`)
)

func ldDuration(s string) string {
	m := reDuration.FindStringSubmatch(s)
	if m == nil {
		return ""
	}
	d, _ := strconv.Atoi(m[1])
	h, _ := strconv.Atoi(m[2])
	min, _ := strconv.Atoi(m[3])
	min += (d*24 + h) * 60
	h, min = min/60, min%60
	switch {
	case h > 0 && min > 0:
		return fmt.Sprintf("%d hr %d min", h, min)
	case h > 0:
		return fmt.Sprintf("%d hr", h)
	case min > 0:
		return fmt.Sprintf("%d min", min)
	}
	return ""
}

func clean(s string) string {
	return strings.Join(strings.Fields(reAnyTag.ReplaceAllString(reBlockTag.ReplaceAllString(html.UnescapeString(s), " "), "")), " ")
}

func cleanAll(in []string) []string {
	for i := range in {
		in[i] = clean(in[i])
	}
	return in
}

func text(v any) string {
	switch t := v.(type) {
	case string:
		return clean(t)
	case float64:
		return strconv.FormatFloat(t, 'f', -1, 64)
	case []any:
		if len(t) > 0 {
			return text(t[0])
		}
	}
	return ""
}

func nameOf(v any) string {
	if m, ok := v.(map[string]any); ok {
		return text(m["name"])
	}
	return text(v)
}

func stringList(v any) []string {
	switch t := v.(type) {
	case []any:
		var out []string
		for _, e := range t {
			if s := text(e); s != "" {
				out = append(out, s)
			}
		}
		return out
	default:
		if s := text(v); s != "" {
			return []string{s}
		}
	}
	return nil
}
