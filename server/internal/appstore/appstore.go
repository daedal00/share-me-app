// Package appstore verifies the signed data StoreKit 2 gives the app (JWS), so the server can tell
// a real ShareMe install and an active subscription from a forged request without user accounts.
package appstore

import (
	"crypto/ecdsa"
	"crypto/sha256"
	"crypto/x509"
	"encoding/asn1"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"math/big"
	"os"
	"strings"
	"time"
)

var (
	// Marker extensions Apple puts in its App Store signing certificates.
	oidLeaf         = asn1.ObjectIdentifier{1, 2, 840, 113635, 100, 6, 11, 1}
	oidIntermediate = asn1.ObjectIdentifier{1, 2, 840, 113635, 100, 6, 2, 1}
)

// ErrInvalid is returned for anything that doesn't verify. Details are wrapped for logs only.
var ErrInvalid = errors.New("invalid App Store signature")

type Verifier struct {
	Root         *x509.Certificate
	BundleID     string
	ProductIDs   map[string]bool // products that unlock Pro
	AllowSandbox bool            // TestFlight and App Review use the sandbox
	Now          func() time.Time
}

// LoadRoot reads Apple Root CA - G3 (DER or PEM), from https://www.apple.com/certificateauthority/.
func LoadRoot(path string) (*x509.Certificate, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	if block, _ := pem.Decode(raw); block != nil {
		raw = block.Bytes
	}
	return x509.ParseCertificate(raw)
}

type payload struct {
	BundleID         string `json:"bundleId"`
	AppTransactionID string `json:"appTransactionId"`
	// AppTransaction calls it receiptType, transactions call it environment.
	ReceiptType string `json:"receiptType"`
	Environment string `json:"environment"`
	// When Apple signed this (milliseconds); the two types name it differently too.
	ReceiptCreated int64 `json:"receiptCreationDate"`
	Signed         int64 `json:"signedDate"`
	// Transactions only.
	ProductID      string `json:"productId"`
	ExpiresDate    int64  `json:"expiresDate"`
	RevocationDate int64  `json:"revocationDate"`
}

// AppID verifies an AppTransaction and returns its appTransactionId: stable per Apple Account and
// app, and the same across the customer's devices and reinstalls. Testers get ids of their own.
func (v *Verifier) AppID(jws string) (string, error) {
	p, err := v.verify(jws)
	if err != nil {
		return "", err
	}
	if p.AppTransactionID == "" || p.ProductID != "" {
		return "", fmt.Errorf("%w: not an app transaction", ErrInvalid)
	}
	return p.customer(), nil
}

// customer keeps the sandbox apart, where purchases are free, so one never counts for an App Store install.
func (p *payload) customer() string {
	if p.environment() == "Sandbox" {
		return "sandbox:" + p.AppTransactionID
	}
	return p.AppTransactionID
}

func (p *payload) environment() string {
	if p.Environment != "" {
		return p.Environment
	}
	return p.ReceiptType
}

// IsPro reports whether jws is a current Pro transaction belonging to appID.
func (v *Verifier) IsPro(jws, appID string) (bool, error) {
	p, err := v.verify(jws)
	if err != nil {
		return false, err
	}
	if p.customer() != appID {
		return false, fmt.Errorf("%w: transaction belongs to another customer", ErrInvalid)
	}
	return v.ProductIDs[p.ProductID] && p.RevocationDate == 0 && time.UnixMilli(p.ExpiresDate).After(v.now()), nil
}

func (v *Verifier) now() time.Time {
	if v.Now != nil {
		return v.Now()
	}
	return time.Now()
}

func (v *Verifier) verify(jws string) (*payload, error) {
	fail := func(format string, args ...any) (*payload, error) {
		return nil, fmt.Errorf("%w: %s", ErrInvalid, fmt.Sprintf(format, args...))
	}
	parts := strings.Split(jws, ".")
	if len(parts) != 3 || len(jws) > 32<<10 {
		return fail("malformed")
	}
	var header struct {
		Alg string   `json:"alg"`
		X5C []string `json:"x5c"`
	}
	if err := decodePart(parts[0], &header); err != nil {
		return fail("header")
	}
	if header.Alg != "ES256" || len(header.X5C) != 3 {
		return fail("alg %q with %d certificates", header.Alg, len(header.X5C))
	}
	// The third certificate is Apple's root as sent by the client. It is ignored: only the pinned root counts.
	leaf, err := parseCert(header.X5C[0])
	if err != nil {
		return fail("leaf")
	}
	intermediate, err := parseCert(header.X5C[1])
	if err != nil {
		return fail("intermediate")
	}
	if !hasExtension(leaf, oidLeaf) || !hasExtension(intermediate, oidIntermediate) {
		return fail("not an App Store signing certificate")
	}

	key, ok := leaf.PublicKey.(*ecdsa.PublicKey)
	sig, err := base64.RawURLEncoding.DecodeString(parts[2])
	if !ok || err != nil || len(sig) != 64 {
		return fail("signature encoding")
	}
	digest := sha256.Sum256([]byte(parts[0] + "." + parts[1]))
	if !ecdsa.Verify(key, digest[:], new(big.Int).SetBytes(sig[:32]), new(big.Int).SetBytes(sig[32:])) {
		return fail("signature")
	}

	var p payload
	if err := decodePart(parts[1], &p); err != nil {
		return fail("payload")
	}
	// Judge the certificates as of signing time: an old but genuine purchase record outlives the
	// certificate that signed it. The date is itself covered by the signature checked above.
	at := v.now()
	if ms := max(p.Signed, p.ReceiptCreated); ms > 0 && time.UnixMilli(ms).Before(at) {
		at = time.UnixMilli(ms)
	}
	roots, intermediates := x509.NewCertPool(), x509.NewCertPool()
	roots.AddCert(v.Root)
	intermediates.AddCert(intermediate)
	if _, err := leaf.Verify(x509.VerifyOptions{
		Roots: roots, Intermediates: intermediates, CurrentTime: at,
		KeyUsages: []x509.ExtKeyUsage{x509.ExtKeyUsageAny},
	}); err != nil {
		return fail("chain: %v", err)
	}

	if p.BundleID != v.BundleID {
		return fail("bundle %q", p.BundleID)
	}
	if env := p.environment(); env != "Production" && !(env == "Sandbox" && v.AllowSandbox) {
		return fail("environment %q", env)
	}
	return &p, nil
}

func decodePart(s string, out any) error {
	raw, err := base64.RawURLEncoding.DecodeString(s)
	if err != nil {
		return err
	}
	return json.Unmarshal(raw, out)
}

func parseCert(s string) (*x509.Certificate, error) {
	der, err := base64.StdEncoding.DecodeString(s)
	if err != nil {
		return nil, err
	}
	return x509.ParseCertificate(der)
}

func hasExtension(c *x509.Certificate, oid asn1.ObjectIdentifier) bool {
	for _, e := range c.Extensions {
		if e.Id.Equal(oid) {
			return true
		}
	}
	return false
}
