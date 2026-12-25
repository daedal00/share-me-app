package main

import (
	"bytes"
	"log/slog"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestStartingWithoutAKeyIsSaidOnce(t *testing.T) {
	for _, name := range []string{"ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_PROFILE", "ANTHROPIC_FEDERATION_RULE_ID",
		"ANTHROPIC_ORGANIZATION_ID", "ANTHROPIC_IDENTITY_TOKEN", "ANTHROPIC_IDENTITY_TOKEN_FILE"} {
		t.Setenv(name, "")
	}
	t.Setenv("HOME", t.TempDir())
	t.Setenv("ANTHROPIC_CONFIG_DIR", t.TempDir())
	var out bytes.Buffer
	if model(slog.New(slog.NewTextHandler(&out, nil))) != nil {
		t.Error("there is no model without a key")
	}
	if strings.Count(out.String(), "ANTHROPIC_API_KEY") != 1 || strings.Count(out.String(), "\n") != 1 {
		t.Errorf("logged: %q", out.String())
	}
}

func TestCanSave(t *testing.T) {
	dir := t.TempDir()
	check := canSave(filepath.Join(dir, "a.db"), filepath.Join(dir, "b.db"))
	if err := check(); err != nil {
		t.Fatal(err)
	}
	if left, _ := os.ReadDir(dir); len(left) != 0 {
		t.Errorf("left %v behind", left)
	}
	if err := canSave(filepath.Join(dir, "gone", "a.db"))(); err == nil {
		t.Error("a folder that isn't there can't be written to")
	}
}
