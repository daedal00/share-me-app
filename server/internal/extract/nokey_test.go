package extract

import (
	"testing"

	"github.com/anthropics/anthropic-sdk-go/v2/option"
)

// Reads the SDK's own answer, so this also tells when a new version of it words that differently.
func TestItIsKnownAtTheStartWhetherThereAreCredentials(t *testing.T) {
	for _, name := range []string{"ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_PROFILE", "ANTHROPIC_FEDERATION_RULE_ID",
		"ANTHROPIC_ORGANIZATION_ID", "ANTHROPIC_IDENTITY_TOKEN", "ANTHROPIC_IDENTITY_TOKEN_FILE"} {
		t.Setenv(name, "")
	}
	t.Setenv("HOME", t.TempDir())
	t.Setenv("ANTHROPIC_CONFIG_DIR", t.TempDir())
	if NewClaude("", "").HasCredentials() {
		t.Error("found credentials where there are none")
	}
	// Nothing may be sent to find out.
	nowhere := option.WithBaseURL("http://nobody.invalid")
	t.Setenv("ANTHROPIC_API_KEY", "not-a-key")
	if !NewClaude("", "", nowhere).HasCredentials() {
		t.Error("missed an API key")
	}
}
