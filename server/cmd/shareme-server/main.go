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
//	ANTHROPIC_API_KEY     Claude API key (or sign in with `ant auth login`). Without either nothing is read with AI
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
// Shared collections, which are off unless the first is set:
//
//	SHAREME_SHARED=on         let people share collections; the server can't read what's in them
//	SHAREME_SHARED_DATA       their own database file (default shared.db)
//	SHAREME_SHARED_BACKUP     file that gets a fresh copy of it every hour, and within a minute or so of someone's access
//	                          ending, for you to encrypt and send elsewhere. Restoring that copy needs nothing else
//	SHAREME_APP_ID            team ID and bundle ID, like ABCDE12345.com.example.shareme, so that invites open the app
//	SHAREME_SHARED_RESTORED   after restoring a copy made any other way, such as a disk snapshot, set this to
//	                          something new, like the date. Phones then repeat what the copy had missed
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
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"

	"github.com/daedal00/share_me/server/internal/api"
	"github.com/daedal00/share_me/server/internal/appstore"
	"github.com/daedal00/share_me/server/internal/extract"
	"github.com/daedal00/share_me/server/internal/instagram"
	"github.com/daedal00/share_me/server/internal/shared"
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
		Extractor: extract.NewService(fetcher, model(logger), db, concurrency),
		Token:     os.Getenv("SHAREME_API_TOKEN"),
		Open:      os.Getenv("SHAREME_ALLOW_OPEN") == "1",
		Usage:     db,
		Limits:    limits,
		Logger:    logger,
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
	backup := os.Getenv("SHAREME_SHARED_BACKUP")
	switch on := os.Getenv("SHAREME_SHARED"); on {
	case "", "off":
	case "on":
		if server.Shared, err = shared.Open(env("SHAREME_SHARED_DATA", "shared.db"), os.Getenv("SHAREME_SHARED_RESTORED")); err != nil {
			return fmt.Errorf("open shared collections: %w", err)
		}
		defer server.Shared.Close()
		if err := checkBackup(backup, env("SHAREME_DATA", "shareme.db"), env("SHAREME_SHARED_DATA", "shared.db")); err != nil {
			return err
		}
		if backup == "" {
			logger.Warn("SHAREME_SHARED_BACKUP isn't set: losing this disk would lose every shared collection")
		}
	default:
		return fmt.Errorf("SHAREME_SHARED must be on or off, got %q", on)
	}
	if server.AppID = os.Getenv("SHAREME_APP_ID"); server.AppID != "" && !api.ValidAppID(server.AppID) {
		return errors.New("SHAREME_APP_ID must be a team ID, a dot and a bundle ID, like ABCDE12345.com.example.shareme")
	}
	databases := []string{env("SHAREME_DATA", "shareme.db")}
	if server.Shared != nil {
		databases = append(databases, env("SHAREME_SHARED_DATA", "shared.db"))
	}
	server.CanSave = canSave(databases...)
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
			if server.Shared != nil {
				if err := server.Shared.Sweep(); err != nil {
					logger.Error("sweep shared collections", "err", err)
				}
				if used := server.Shared.Used(); used > server.Shared.MaxFile/10*8 {
					logger.Warn("shared collections are filling up: past the limit nobody can start one", "used", used, "limit", server.Shared.MaxFile)
				}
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

	if server.Shared != nil && backup != "" {
		go backUp(ctx, server.Shared, backup, logger)
	}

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

// model is nil if there is nothing to call one with. The server still starts: cached results, what pages say
// about themselves and shared collections need none.
func model(logger *slog.Logger) extract.Model {
	claude := extract.NewClaude(os.Getenv("SHAREME_MODEL"), os.Getenv("SHAREME_EFFORT"))
	if !claude.HasCredentials() {
		logger.Warn("no AI key, so posts that need AI to be read are answered as not available: set ANTHROPIC_API_KEY")
		return nil
	}
	return claude
}

// canSave writes a file next to each database and removes it. A small write to a database can succeed on a full
// disk, in room the file already has, so this asks the disk for new room: more than a small database grows by.
func canSave(databases ...string) func() error {
	return func() error {
		for _, database := range databases {
			if err := tryWrite(filepath.Join(filepath.Dir(database), ".can-save")); err != nil {
				return err
			}
		}
		return nil
	}
}

func tryWrite(path string) (err error) {
	f, err := os.OpenFile(path, os.O_WRONLY|os.O_CREATE|os.O_TRUNC, 0o600)
	if err != nil {
		return err
	}
	defer func() { err = errors.Join(err, f.Close(), os.Remove(path)) }()
	if _, err := f.Write(make([]byte, 1<<20)); err != nil {
		return err
	}
	return f.Sync()
}

// checkBackup refuses a path that would put the backup over a database in use. Call it once those exist.
func checkBackup(path string, live ...string) error {
	if path == "" {
		return nil
	}
	for _, target := range []string{path, path + ".plain", path + ".part"} { // the last two are used on the way
		there, err := os.Stat(target)
		if err != nil {
			continue
		}
		for _, name := range live {
			if used, err := os.Stat(name); err == nil && os.SameFile(there, used) {
				return fmt.Errorf("SHAREME_SHARED_BACKUP can't be %s, which is in use", name)
			}
		}
	}
	return nil
}

// backUp copies the shared collections every hour, and soon after someone's access ends. At most once a minute: it copies
// everything.
func backUp(ctx context.Context, db *shared.Store, path string, logger *slog.Logger) {
	tick := time.NewTicker(time.Hour)
	defer tick.Stop()
	for {
		if err := db.Backup(path); err != nil {
			logger.Error("back up shared collections", "err", err)
		}
		select {
		case <-ctx.Done():
			return
		case <-time.After(time.Minute):
		}
		select {
		case <-ctx.Done():
			return
		case <-tick.C:
		case <-db.Important:
		}
	}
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
