package appstore

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/asn1"
	"encoding/base64"
	"encoding/json"
	"errors"
	"math/big"
	"strings"
	"testing"
	"time"
)

type chain struct {
	root *x509.Certificate
	x5c  []string
	key  *ecdsa.PrivateKey
}

func newChain(t *testing.T, leafOID asn1.ObjectIdentifier, notAfter time.Time) chain {
	t.Helper()
	mk := func(serial int64, cn string, ca bool, oid asn1.ObjectIdentifier, parent *x509.Certificate, parentKey *ecdsa.PrivateKey, end time.Time) (*x509.Certificate, *ecdsa.PrivateKey) {
		key, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
		tpl := &x509.Certificate{SerialNumber: big.NewInt(serial), Subject: pkix.Name{CommonName: cn},
			NotBefore: time.Now().AddDate(-3, 0, 0), NotAfter: end, IsCA: ca, BasicConstraintsValid: true}
		if ca {
			tpl.KeyUsage = x509.KeyUsageCertSign
		}
		if oid != nil {
			tpl.ExtraExtensions = []pkix.Extension{{Id: oid, Value: []byte{5, 0}}}
		}
		if parent == nil {
			parent, parentKey = tpl, key
		}
		der, err := x509.CreateCertificate(rand.Reader, tpl, parent, &key.PublicKey, parentKey)
		if err != nil {
			t.Fatal(err)
		}
		cert, _ := x509.ParseCertificate(der)
		return cert, key
	}
	far := time.Now().AddDate(10, 0, 0)
	root, rootKey := mk(1, "root", true, nil, nil, nil, far)
	mid, midKey := mk(2, "mid", true, oidIntermediate, root, rootKey, far)
	leaf, leafKey := mk(3, "leaf", false, leafOID, mid, midKey, notAfter)
	c := chain{root: root, key: leafKey}
	for _, cert := range []*x509.Certificate{leaf, mid, root} {
		c.x5c = append(c.x5c, base64.StdEncoding.EncodeToString(cert.Raw))
	}
	return c
}

func (c chain) sign(t *testing.T, claims map[string]any) string {
	t.Helper()
	part := func(v any) string {
		raw, _ := json.Marshal(v)
		return base64.RawURLEncoding.EncodeToString(raw)
	}
	body := part(map[string]any{"alg": "ES256", "x5c": c.x5c}) + "." + part(claims)
	digest := sha256.Sum256([]byte(body))
	r, s, err := ecdsa.Sign(rand.Reader, c.key, digest[:])
	if err != nil {
		t.Fatal(err)
	}
	sig := make([]byte, 64)
	r.FillBytes(sig[:32])
	s.FillBytes(sig[32:])
	return body + "." + base64.RawURLEncoding.EncodeToString(sig)
}

const bundle = "com.example.shareme"

func appClaims() map[string]any {
	return map[string]any{"bundleId": bundle, "appTransactionId": "700", "receiptType": "Production"}
}

func proClaims() map[string]any {
	return map[string]any{"bundleId": bundle, "appTransactionId": "700", "environment": "Production",
		"productId": "pro", "expiresDate": time.Now().Add(time.Hour).UnixMilli(), "signedDate": time.Now().UnixMilli()}
}

func with(m map[string]any, k string, v any) map[string]any { m[k] = v; return m }

func TestVerify(t *testing.T) {
	good := newChain(t, oidLeaf, time.Now().AddDate(1, 0, 0))
	v := &Verifier{Root: good.root, BundleID: bundle, ProductIDs: map[string]bool{"pro": true}}

	id, err := v.AppID(good.sign(t, appClaims()))
	if err != nil || id != "700" {
		t.Fatalf("AppID = %q, %v", id, err)
	}
	if pro, err := v.IsPro(good.sign(t, proClaims()), "700"); !pro || err != nil {
		t.Fatalf("IsPro = %v, %v", pro, err)
	}

	rejected := map[string]string{
		"attacker's own chain":  newChain(t, oidLeaf, time.Now().AddDate(1, 0, 0)).sign(t, appClaims()),
		"leaf without marker":   newChain(t, nil, time.Now().AddDate(1, 0, 0)).sign(t, appClaims()),
		"other app":             good.sign(t, with(appClaims(), "bundleId", "com.evil")),
		"sandbox when disabled": good.sign(t, with(appClaims(), "receiptType", "Sandbox")),
		"xcode":                 good.sign(t, with(appClaims(), "receiptType", "Xcode")),
		"purchase as app proof": good.sign(t, proClaims()),
		"garbage":               "a.b.c",
		"empty":                 "",
	}
	// Swap the payload but keep the signature.
	parts := strings.Split(good.sign(t, appClaims()), ".")
	raw, _ := json.Marshal(with(appClaims(), "appTransactionId", "1"))
	rejected["tampered payload"] = parts[0] + "." + base64.RawURLEncoding.EncodeToString(raw) + "." + parts[2]
	for name, jws := range rejected {
		if _, err := v.AppID(jws); !errors.Is(err, ErrInvalid) {
			t.Errorf("%s: err = %v, want ErrInvalid", name, err)
		}
	}

	for name, claims := range map[string]map[string]any{
		"expired":       with(proClaims(), "expiresDate", time.Now().Add(-time.Hour).UnixMilli()),
		"refunded":      with(proClaims(), "revocationDate", time.Now().UnixMilli()),
		"other product": with(proClaims(), "productId", "tip"),
	} {
		if pro, _ := v.IsPro(good.sign(t, claims), "700"); pro {
			t.Errorf("%s subscription counted as Pro", name)
		}
	}
	if pro, err := v.IsPro(good.sign(t, proClaims()), "701"); pro || err == nil {
		t.Error("someone else's subscription was accepted")
	}
	v.AllowSandbox = true
	sandbox, err := v.AppID(good.sign(t, with(appClaims(), "receiptType", "Sandbox")))
	if err != nil || sandbox == "700" {
		t.Errorf("sandbox: %q, %v; want an id of its own", sandbox, err)
	}
	// Sandbox purchases are free, so one can't make a real install Pro.
	purchase := good.sign(t, with(proClaims(), "environment", "Sandbox"))
	if pro, err := v.IsPro(purchase, "700"); pro || err == nil {
		t.Error("a sandbox purchase unlocked Pro for an App Store install")
	}
	if pro, err := v.IsPro(purchase, sandbox); !pro || err != nil {
		t.Errorf("a tester's own purchase: %v, %v", pro, err)
	}
}

func TestOldProofOutlivesItsCertificate(t *testing.T) {
	c := newChain(t, oidLeaf, time.Now().AddDate(-1, 0, 0)) // certificate expired a year ago
	v := &Verifier{Root: c.root, BundleID: bundle}
	signed := time.Now().AddDate(-2, 0, 0).UnixMilli()
	if _, err := v.AppID(c.sign(t, with(appClaims(), "receiptCreationDate", signed))); err != nil {
		t.Errorf("genuine old record rejected: %v", err)
	}
	if _, err := v.AppID(c.sign(t, appClaims())); err == nil {
		t.Error("expired certificate accepted without a signing date")
	}
}
