package extract

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/anthropics/anthropic-sdk-go/v2/option"
)

// Points the SDK at a fake API to check the request we send and the parse of the reply.
func TestClaudeRequestAndParse(t *testing.T) {
	var body map[string]any
	var beta string
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		beta = r.Header.Get("anthropic-beta")
		raw, _ := io.ReadAll(r.Body)
		_ = json.Unmarshal(raw, &body)
		out := `{"category":"place","title":"Devoción","summary":"","recipe":{"servings":"","totalTime":"","ingredients":[],"steps":[]},"place":{"name":"Devoción","address":"69 Grand St","city":"Brooklyn","kind":"Café"},"product":{"price":"","store":"","brand":""},"trip":{"stops":[],"durationDays":0}}`
		resp := map[string]any{
			"id": "msg_1", "type": "message", "role": "assistant", "model": "claude-opus-5-5",
			"stop_reason": "end_turn", "content": []any{map[string]any{"type": "text", "text": out}},
			"usage": map[string]any{"input_tokens": 10, "output_tokens": 10},
		}
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(resp)
	}))
	defer ts.Close()

	c := NewClaude("claude-opus-5-5", "", option.WithBaseURL(ts.URL), option.WithAPIKey("test"))
	ex, err := c.Extract(context.Background(), Input{Text: "cafe 📍 Devoción, 69 Grand St"}, nil)
	if err != nil {
		t.Fatal(err)
	}
	if ex.Category != "place" || ex.Place.Name != "Devoción" || ex.Place.City != "Brooklyn" {
		t.Errorf("extraction = %+v", ex)
	}
	if body["model"] != "claude-opus-5-5" || body["fallbacks"] != "default" {
		t.Errorf("model/fallbacks = %v / %v", body["model"], body["fallbacks"])
	}
	if !strings.Contains(beta, "server-side-fallback-2026-07-01") {
		t.Errorf("beta header = %q", beta)
	}
	oc, _ := body["output_config"].(map[string]any)
	format, _ := oc["format"].(map[string]any)
	schema, _ := format["schema"].(map[string]any)
	if oc["effort"] != "low" || format["type"] != "json_schema" || schema["additionalProperties"] != false {
		t.Errorf("output_config = %v", oc)
	}
	props, _ := schema["properties"].(map[string]any)
	steps := props["recipe"].(map[string]any)["properties"].(map[string]any)["steps"].(map[string]any)
	if !strings.Contains(steps["description"].(string), "no numbering") {
		t.Errorf("description truncated: %v", steps["description"])
	}
	if _, isThinking := body["thinking"]; isThinking {
		t.Error("thinking should be left unset on Opus 5.5")
	}
}

func TestDefaultIsHaikuWithoutFallback(t *testing.T) {
	var body map[string]any
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_ = json.NewDecoder(r.Body).Decode(&body)
		w.WriteHeader(http.StatusBadRequest)
	}))
	defer ts.Close()
	_, _ = NewClaude("", "", option.WithBaseURL(ts.URL), option.WithAPIKey("test")).Extract(context.Background(), Input{Text: "x"}, nil)
	if _, sent := body["fallbacks"]; sent || body["model"] != "claude-haiku-5-5" {
		t.Errorf("body = %v", body)
	}
}
