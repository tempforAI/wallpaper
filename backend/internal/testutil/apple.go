package testutil

import (
	"crypto"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/asn1"
	"encoding/base64"
	"encoding/json"
	"math/big"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/golang-jwt/jwt/v5"
)

// AppleStoreCA is a test certificate chain shaped like Apple's StoreKit
// signing chain (root -> intermediate with the WWDR marker OID -> leaf with
// the receipt-signing marker OID).
type AppleStoreCA struct {
	Root     *x509.Certificate
	Inter    *x509.Certificate
	Leaf     *x509.Certificate
	LeafKey  *ecdsa.PrivateKey
	RootPool *x509.CertPool
}

var (
	oidLeafMarker  = asn1.ObjectIdentifier{1, 2, 840, 113635, 100, 6, 11, 1}
	oidInterMarker = asn1.ObjectIdentifier{1, 2, 840, 113635, 100, 6, 2, 1}
)

// NewAppleStoreCA generates a fresh test chain. withMarkers=false omits the
// Apple marker extensions (to test that they are required).
func NewAppleStoreCA(t testing.TB, withMarkers bool) *AppleStoreCA {
	t.Helper()
	mk := func(tmpl, parent *x509.Certificate, pub, signer any) *x509.Certificate {
		der, err := x509.CreateCertificate(rand.Reader, tmpl, parent, pub, signer)
		if err != nil {
			t.Fatal(err)
		}
		c, err := x509.ParseCertificate(der)
		if err != nil {
			t.Fatal(err)
		}
		return c
	}
	key := func() *ecdsa.PrivateKey {
		k, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
		if err != nil {
			t.Fatal(err)
		}
		return k
	}
	now := time.Now()
	rootKey, interKey, leafKey := key(), key(), key()
	rootT := &x509.Certificate{
		SerialNumber: big.NewInt(1), Subject: pkix.Name{CommonName: "Test Apple Root CA - G3"},
		NotBefore: now.Add(-time.Hour), NotAfter: now.Add(24 * time.Hour),
		IsCA: true, BasicConstraintsValid: true, KeyUsage: x509.KeyUsageCertSign,
	}
	root := mk(rootT, rootT, &rootKey.PublicKey, rootKey)
	interT := &x509.Certificate{
		SerialNumber: big.NewInt(2), Subject: pkix.Name{CommonName: "Test Apple WWDR CA G6"},
		NotBefore: now.Add(-time.Hour), NotAfter: now.Add(24 * time.Hour),
		IsCA: true, BasicConstraintsValid: true, KeyUsage: x509.KeyUsageCertSign,
	}
	leafT := &x509.Certificate{
		SerialNumber: big.NewInt(3), Subject: pkix.Name{CommonName: "Test Prod ECC Mac App Store and iTunes Store Receipt Signing"},
		NotBefore: now.Add(-time.Hour), NotAfter: now.Add(24 * time.Hour), KeyUsage: x509.KeyUsageDigitalSignature,
	}
	if withMarkers {
		interT.ExtraExtensions = []pkix.Extension{{Id: oidInterMarker, Value: []byte{0x05, 0x00}}}
		leafT.ExtraExtensions = []pkix.Extension{{Id: oidLeafMarker, Value: []byte{0x05, 0x00}}}
	}
	inter := mk(interT, root, &interKey.PublicKey, rootKey)
	leaf := mk(leafT, inter, &leafKey.PublicKey, interKey)
	pool := x509.NewCertPool()
	pool.AddCert(root)
	return &AppleStoreCA{Root: root, Inter: inter, Leaf: leaf, LeafKey: leafKey, RootPool: pool}
}

// Sign produces a compact JWS (ES256, x5c chain) over payload.
func (ca *AppleStoreCA) Sign(t testing.TB, payload any) string {
	t.Helper()
	header := map[string]any{"alg": "ES256", "x5c": []string{
		base64.StdEncoding.EncodeToString(ca.Leaf.Raw),
		base64.StdEncoding.EncodeToString(ca.Inter.Raw),
		base64.StdEncoding.EncodeToString(ca.Root.Raw),
	}}
	hb, _ := json.Marshal(header)
	pb, err := json.Marshal(payload)
	if err != nil {
		t.Fatal(err)
	}
	signing := base64.RawURLEncoding.EncodeToString(hb) + "." + base64.RawURLEncoding.EncodeToString(pb)
	digest := sha256.Sum256([]byte(signing))
	r, s, err := ecdsa.Sign(rand.Reader, ca.LeafKey, digest[:])
	if err != nil {
		t.Fatal(err)
	}
	sig := make([]byte, 64)
	r.FillBytes(sig[:32])
	s.FillBytes(sig[32:])
	return signing + "." + base64.RawURLEncoding.EncodeToString(sig)
}

// AppleTransaction builds a StoreKit 2 transaction payload.
func AppleTransaction(bundleID, productID, txID, originalID, accountToken string, purchased time.Time, expires *time.Time) map[string]any {
	p := map[string]any{
		"transactionId": txID, "originalTransactionId": originalID, "bundleId": bundleID,
		"productId": productID, "purchaseDate": purchased.UnixMilli(), "type": "Consumable",
		"environment": "Sandbox", "signedDate": time.Now().UnixMilli(),
	}
	if accountToken != "" {
		p["appAccountToken"] = accountToken
	}
	if expires != nil {
		p["expiresDate"] = expires.UnixMilli()
		p["type"] = "Auto-Renewable Subscription"
	}
	return p
}

// AppleIDProvider is a fake Sign in with Apple key server.
type AppleIDProvider struct {
	Key    *rsa.PrivateKey
	KID    string
	Server *httptest.Server
}

// NewAppleIDProvider starts a JWKS server with a fresh RSA key.
func NewAppleIDProvider(t testing.TB) *AppleIDProvider {
	t.Helper()
	k, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	p := &AppleIDProvider{Key: k, KID: "test-kid"}
	p.Server = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		_ = json.NewEncoder(w).Encode(map[string]any{"keys": []map[string]string{{
			"kty": "RSA", "kid": p.KID, "alg": "RS256", "use": "sig",
			"n": base64.RawURLEncoding.EncodeToString(k.N.Bytes()),
			"e": base64.RawURLEncoding.EncodeToString(big.NewInt(int64(k.E)).Bytes()),
		}}})
	}))
	t.Cleanup(p.Server.Close)
	return p
}

// Token signs an identity token.
func (p *AppleIDProvider) Token(t testing.TB, sub, aud, email string) string {
	t.Helper()
	return p.TokenWith(t, jwt.MapClaims{
		"iss": "https://appleid.apple.com", "aud": aud, "sub": sub, "email": email, "email_verified": "true",
		"iat": time.Now().Unix(), "exp": time.Now().Add(10 * time.Minute).Unix(),
	}, p.Key)
}

// TokenWith signs arbitrary claims with key.
func (p *AppleIDProvider) TokenWith(t testing.TB, claims jwt.MapClaims, key crypto.Signer) string {
	t.Helper()
	tok := jwt.NewWithClaims(jwt.SigningMethodRS256, claims)
	tok.Header["kid"] = p.KID
	s, err := tok.SignedString(key)
	if err != nil {
		t.Fatal(err)
	}
	return s
}
