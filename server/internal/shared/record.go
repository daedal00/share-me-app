package shared

import (
	"encoding/base64"
	"encoding/json"
)

// The record format, as ShareMeKit's SealedRecord writes it. Everything but Sealed is readable here; none of it can
// be changed without the phones noticing.
type Record struct {
	Format       int    `json:"format"`
	Kind         string `json:"kind"`
	Subject      string `json:"subject"`
	Author       string `json:"author"`
	KeyNumber    int64  `json:"keyNumber"`
	Installation string `json:"installation"`
	Count        int64  `json:"count"`
	Sealed       string `json:"sealed"`
}

const (
	format    = 1
	overhead  = 28     // a nonce and a tag
	block     = 1_024  // contents are padded to a multiple of this
	maxRecord = 16_384 // before encryption

	maxKeys   = 1 + 32 + maxRecord + 16  // a format number, the sender's key and a tag
	maxInvite = 1 + maxRecord + overhead // a format number
)

func (r Record) slot() string { return r.Kind + "/" + r.Subject }

// parseRecord takes only what a phone would write: anything else would sit here and break other people's phones.
func parseRecord(raw json.RawMessage) (Record, bool) {
	var r Record
	if json.Unmarshal(raw, &r) != nil || r.Format != format || r.KeyNumber < 1 || r.Count < 1 {
		return r, false
	}
	switch r.Kind {
	case "info", "member", "save", "done", "removed":
	default:
		return r, false
	}
	if !ValidID(r.Subject) || !ValidID(r.Author) || !ValidID(r.Installation) {
		return r, false
	}
	size, ok := sealedSize(r.Sealed)
	if r.Kind == "done" || r.Kind == "removed" { // there can be many, and they say very little
		return r, ok && size == block+overhead
	}
	return r, ok && size > overhead && size <= maxRecord+overhead && (size-overhead)%block == 0
}

// ValidID reports whether text is 16 bytes in the one spelling the app uses, so two IDs never mean the same thing.
func ValidID(text string) bool { return validBytes(text, 16) }

// validBytes reports whether text is size bytes of unpadded URL-safe base64.
func validBytes(text string, size int) bool {
	if len(text) != base64.RawURLEncoding.EncodedLen(size) {
		return false
	}
	raw, err := base64.RawURLEncoding.Strict().DecodeString(text)
	return err == nil && len(raw) == size
}

// sealedSize is how many bytes standard base64 text holds. Go skips line breaks in it, and the app doesn't.
func sealedSize(text string) (int, bool) {
	raw, err := base64.StdEncoding.Strict().DecodeString(text)
	return len(raw), err == nil && base64.StdEncoding.EncodedLen(len(raw)) == len(text)
}

// validMessage checks something encrypted that only its reader can check further.
func validMessage(text string, most int) bool {
	size, ok := sealedSize(text)
	return ok && size > overhead && size <= most
}
