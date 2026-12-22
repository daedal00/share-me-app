// Command shareme-server is the ShareMe backend. It reads public links server-side and answers from
// the cheapest source that can: a cache shared by all users, the page's own structured data, and
// only then Claude.
//
// Who may call it (at least one is required):
//
//	SHAREME_API_TOKEN     a secret for your own use: clients send Authorization: Bearer <token>
//	SHAREME_BUNDLE_ID     accept genuine App Store installs of this app; needs APPLE_ROOT_CA
//	APPLE_ROOT_CA         path to AppleRootCA-G3.cer (apple.com/certificateauthority)
//	SHAREME_ALLOW_OPEN=1  no check at all, for local development
//
// Other configuration:
//
//	ANTHROPIC_API_KEY     Claude API key (or sign in with `ant auth login`)
//	PORT                  listen port (default 8080)
//	SHAREME_DATA          database file (default shareme.db)
//	SHAREME_PRO_PRODUCTS  comma-separated product ids that unlock Pro
//	SHAREME_SANDBOX=0     refuse sandbox purchases (TestFlight and App Review need them)
//	SHAREME_FREE_MONTHLY  model calls per free customer per month (default 5)
//	SHAREME_PRO_MONTHLY   model calls per Pro customer per month (default 300)
//	SHAREME_DAILY         model calls per day for the whole server (default 1000)
//	SHAREME_MODEL         model id (default claude-haiku-5-5)
//	SHAREME_EFFORT        low | medium | high (default low)
//	SHAREME_CONCURRENCY   max concurrent model calls (default 8)
//	SHAREME_FEATURES      show or hide parts of the app, like "catchUp=off,suggestions=on"
//	SHAREME_SUGGESTIONS   JSON file of sponsored suggestions (default none)
//
// Saving by Instagram message (all four, or none):
//
//	INSTAGRAM_USERNAME      the account people send posts to, without the @
//	INSTAGRAM_ACCESS_TOKEN  its long-lived token; renewed automatically
//	INSTAGRAM_APP_SECRET    proves deliveries come from Meta
//	INSTAGRAM_VERIFY_TOKEN  any secret you also type into Meta's webhook form
package main

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"strings"
	"syscall"
	"time"

	"github.com/daedal00/share_me/server/internal/api"
	"github.com/daedal00/share_me/server/internal/appstore"
	"github.com/daedal00/share_me/server/internal/extract"
	"github.com/daedal00/share_me/server/internal/instagram"
	"github.com/daedal00/share_me/server/internal/store"
)

func main() {
	logger := slog.New(slog.NewJSONHandler(os.Stdout, nil))
	slog.SetDefault(logger)
	if err := run(logger); err != nil {
		logger.Error("exiting", "err", err)
		os.Exit(1)
	}
}

func run(logger *slog.Logger) error {
	limits := api.Limits{PerMinute: 30, PerDay: 500}
	concurrency := 0
	for _, v := range []struct {
		name     string
		out      *int
		fallback int
	}{
		{"SHAREME_FREE_MONTHLY", &limits.FreeMonthly, 5},
		{"SHAREME_PRO_MONTHLY", &limits.ProMonthly, 300},
		{"SHAREME_DAILY", &limits.Daily, 1000},
		{"SHAREME_CONCURRENCY", &concurrency, 8},
	} {
		n, err := envInt(v.name, v.fallback)
		if err != nil {
			return err
		}
		*v.out = n
	}

	db, err := store.Open(env("SHAREME_DATA", "shareme.db"))
	if err != nil {
		return fmt.Errorf("open database: %w", err)
	}
	defer db.Close()

	// Instagram asks that its pages not be collected automatically. The phone sends what it has.
	fetcher := extract.NewFetcher()
	fetcher.Avoid = []string{"instagram"}

	server := &api.Server{
		Extractor: extract.NewService(fetcher,
			extract.NewClaude(os.Getenv("SHAREME_MODEL"), os.Getenv("SHAREME_EFFORT")), db, concurrency),
		Token:  os.Getenv("SHAREME_API_TOKEN"),
		Open:   os.Getenv("SHAREME_ALLOW_OPEN") == "1",
		Usage:  db,
		Limits: limits,
		Logger: logger,
	}
	if bundle := os.Getenv("SHAREME_BUNDLE_ID"); bundle != "" {
		root, err := appstore.LoadRoot(os.Getenv("APPLE_ROOT_CA"))
		if err != nil {
			return fmt.Errorf("SHAREME_BUNDLE_ID needs APPLE_ROOT_CA: %w", err)
		}
		products := map[string]bool{}
		for _, id := range strings.Split(env("SHAREME_PRO_PRODUCTS", "shareme.pro.yearly,shareme.pro.monthly,shareme.pro.yearly.welcome"), ",") {
			products[strings.TrimSpace(id)] = true
		}
		server.Verifier = &appstore.Verifier{Root: root, BundleID: bundle, ProductIDs: products,
			AllowSandbox: os.Getenv("SHAREME_SANDBOX") != "0"}
	}
	if server.Features, err = api.ParseFeatures(os.Getenv("SHAREME_FEATURES")); err != nil {
		return fmt.Errorf("SHAREME_FEATURES: %w", err)
	}
	if path := os.Getenv("SHAREME_SUGGESTIONS"); path != "" {
		if server.Suggestions, err = api.LoadSuggestions(path); err != nil {
			return fmt.Errorf("SHAREME_SUGGESTIONS: %w", err)
		}
	}
	ig, err := instagramClient(server, db, logger)
	if err != nil {
		return err
	}
	if server.Token == "" && server.Verifier == nil && !server.Open {
		return errors.New("refusing to start without access control: set SHAREME_API_TOKEN, SHAREME_BUNDLE_ID or SHAREME_ALLOW_OPEN=1")
	}
	if server.Open {
		logger.Warn("SHAREME_ALLOW_OPEN is set: anyone who can reach this server can spend your Claude credits")
	}

	httpServer := &http.Server{
		Addr:              ":" + env("PORT", "8080"),
		Handler:           server.Handler(),
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       15 * time.Second,
		WriteTimeout:      90 * time.Second,
		IdleTimeout:       60 * time.Second,
		MaxHeaderBytes:    96 << 10, // two signed App Store proofs fit
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	go func() {
		tick := time.NewTicker(time.Hour)
		defer tick.Stop()
		for {
			if err := db.Sweep(); err != nil {
				logger.Error("sweep", "err", err)
			}
			if ig != nil {
				if err := ig.Renew(ctx, time.Now()); err != nil {
					logger.Error("renew instagram token", "err", err)
				}
			}
			select {
			case <-ctx.Done():
				return
			case <-tick.C:
			}
		}
	}()

	failed := make(chan error, 1)
	go func() {
		logger.Info("listening", "addr", httpServer.Addr)
		failed <- httpServer.ListenAndServe()
	}()
	select {
	case err := <-failed:
		return err
	case <-ctx.Done():
	}
	shutdown, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	return httpServer.Shutdown(shutdown)
}

// instagramClient turns on saving by direct message when it's fully configured.
func instagramClient(server *api.Server, db *store.Store, logger *slog.Logger) (*instagram.Client, error) {
	names := []string{"INSTAGRAM_USERNAME", "INSTAGRAM_ACCESS_TOKEN", "INSTAGRAM_APP_SECRET", "INSTAGRAM_VERIFY_TOKEN"}
	values := map[string]string{}
	var missing []string
	for _, name := range names {
		if values[name] = strings.TrimSpace(os.Getenv(name)); values[name] == "" {
			missing = append(missing, name)
		}
	}
	if len(missing) == len(names) {
		return nil, nil
	}
	if len(missing) > 0 {
		return nil, fmt.Errorf("instagram is only partly set up: missing %s", strings.Join(missing, ", "))
	}
	client := instagram.NewClient(values["INSTAGRAM_ACCESS_TOKEN"], db)
	server.Instagram = &api.Instagram{
		Username: strings.TrimPrefix(values["INSTAGRAM_USERNAME"], "@"),
		Inbox:    db,
		Webhook: &instagram.Webhook{VerifyToken: values["INSTAGRAM_VERIFY_TOKEN"], AppSecret: values["INSTAGRAM_APP_SECRET"],
			Inbox: db, Messenger: client, Logger: logger},
	}
	return client, nil
}

func env(name, fallback string) string {
	if v := os.Getenv(name); v != "" {
		return v
	}
	return fallback
}

func envInt(name string, fallback int) (int, error) {
	v := os.Getenv(name)
	if v == "" {
		return fallback, nil
	}
	n, err := strconv.Atoi(v)
	if err != nil || n < 0 {
		return 0, fmt.Errorf("%s must be a whole number, got %q", name, v)
	}
	return n, nil
}
