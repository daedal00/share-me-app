package instagram

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"sync"
	"time"
)

// TokenStore remembers a renewed access token across restarts. Implemented by store.Store.
type TokenStore interface {
	Get(key string, out any) bool
	Put(key string, value any, ttl time.Duration) error
}

const (
	graphURL   = "https://graph.instagram.com"
	apiVersion = "v25.0"
	renewAfter = 7 * 24 * time.Hour // tokens last 60 days
)

// Client calls the Instagram API as the ShareMe account.
type Client struct {
	Base  string
	HTTP  *http.Client
	store TokenStore
	key   string

	mu    sync.Mutex
	token savedToken
}

type savedToken struct {
	Value   string    `json:"value"`
	Renewed time.Time `json:"renewed"`
}

// NewClient starts from the configured long-lived token, or a newer one it renewed earlier.
func NewClient(token string, tokens TokenStore) *Client {
	sum := sha256.Sum256([]byte(token))
	c := &Client{Base: graphURL, HTTP: &http.Client{Timeout: 15 * time.Second}, store: tokens, key: "igtoken|" + hex.EncodeToString(sum[:8])}
	if tokens == nil || !tokens.Get(c.key, &c.token) || c.token.Value == "" {
		c.token = savedToken{Value: token}
	}
	return c
}

func (c *Client) Send(ctx context.Context, to, text string) error {
	return c.post(ctx, map[string]any{"recipient": map[string]string{"id": to}, "message": map[string]string{"text": text}})
}

func (c *Client) React(ctx context.Context, to, messageID string) error {
	return c.post(ctx, map[string]any{"recipient": map[string]string{"id": to}, "sender_action": "react",
		"payload": map[string]string{"message_id": messageID, "reaction": "love"}})
}

func (c *Client) post(ctx context.Context, body any) error {
	raw, err := json.Marshal(body)
	if err != nil {
		return err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.Base+"/"+apiVersion+"/me/messages", bytes.NewReader(raw))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", "Bearer "+c.current().Value)
	return c.do(req, nil)
}

// Renew extends the access token when it's due. Call it regularly.
func (c *Client) Renew(ctx context.Context, now time.Time) error {
	token := c.current()
	if now.Sub(token.Renewed) < renewAfter {
		return nil
	}
	q := url.Values{"grant_type": {"ig_refresh_token"}, "access_token": {token.Value}}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, c.Base+"/refresh_access_token?"+q.Encode(), nil)
	if err != nil {
		return err
	}
	var out struct {
		AccessToken string `json:"access_token"`
	}
	if err := c.do(req, &out); err != nil {
		return err
	}
	if out.AccessToken == "" {
		return errors.New("instagram: no token in renewal")
	}
	next := savedToken{Value: out.AccessToken, Renewed: now}
	c.mu.Lock()
	c.token = next
	c.mu.Unlock()
	if c.store != nil {
		return c.store.Put(c.key, next, 60*24*time.Hour)
	}
	return nil
}

func (c *Client) current() savedToken {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.token
}

func (c *Client) do(req *http.Request, out any) error {
	res, err := c.HTTP.Do(req)
	if err != nil {
		// The default error repeats the address, which holds the token when renewing.
		var u *url.Error
		if errors.As(err, &u) {
			err = u.Err
		}
		return fmt.Errorf("instagram: %w", err)
	}
	defer res.Body.Close()
	body, _ := io.ReadAll(io.LimitReader(res.Body, 64<<10))
	if res.StatusCode != http.StatusOK {
		var e struct {
			Error struct {
				Message string `json:"message"`
				Code    int    `json:"code"`
			} `json:"error"`
		}
		_ = json.Unmarshal(body, &e)
		return fmt.Errorf("instagram: status %d, code %d: %s", res.StatusCode, e.Error.Code, e.Error.Message)
	}
	if out == nil {
		return nil
	}
	return json.Unmarshal(body, out)
}
