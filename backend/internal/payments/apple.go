package payments

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/sha256"
	"crypto/x509"
	"encoding/asn1"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"math/big"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

// AppleRootCAG3URL is where Apple publishes its Root CA - G3 certificate.
const AppleRootCAG3URL = "https://www.apple.com/certificateauthority/AppleRootCA-G3.cer"

// Marker extensions Apple puts in the StoreKit signing certificates.
var (
	oidAppleLeaf         = asn1.ObjectIdentifier{1, 2, 840, 113635, 100, 6, 11, 1}
	oidAppleIntermediate = asn1.ObjectIdentifier{1, 2, 840, 113635, 100, 6, 2, 1}
)

// AppleJWSVerifier verifies StoreKit 2 JWS (x5c chain up to Apple Root CA G3,
// ES256 signature) and checks the bundle id.
type AppleJWSVerifier struct {
	BundleIDs []string
	Now       func() time.Time

	mu    sync.Mutex
	roots *x509.CertPool
	load  func(context.Context) (*x509.CertPool, error)
}

// NewAppleJWSVerifier creates a verifier with a fixed root pool (tests).
func NewAppleJWSVerifier(roots *x509.CertPool, bundleIDs []string) *AppleJWSVerifier {
	return &AppleJWSVerifier{BundleIDs: bundleIDs, roots: roots, Now: time.Now}
}

// NewAppleJWSVerifierFromConfig loads the root from rootPath (PEM or DER) or,
// when empty, downloads Apple Root CA - G3 and caches it in cacheDir. A failed
// download is retried lazily on first use.
func NewAppleJWSVerifierFromConfig(ctx context.Context, rootPath, cacheDir string, bundleIDs []string, log *slog.Logger) *AppleJWSVerifier {
	v := &AppleJWSVerifier{BundleIDs: bundleIDs, Now: time.Now}
	v.load = func(ctx context.Context) (*x509.CertPool, error) {
		cert, err := loadAppleRoot(ctx, rootPath, cacheDir)
		if err != nil {
			return nil, err
		}
		fp := sha256.Sum256(cert.Raw)
		log.Info("loaded Apple root CA", "subject", cert.Subject.CommonName, "sha256", fmt.Sprintf("%X", fp))
		pool := x509.NewCertPool()
		pool.AddCert(cert)
		return pool, nil
	}
	if _, err := v.rootPool(ctx); err != nil {
		log.Warn("Apple root CA not loaded yet; will retry on first use", "err", err)
	}
	return v
}

func (v *AppleJWSVerifier) rootPool(ctx context.Context) (*x509.CertPool, error) {
	v.mu.Lock()
	defer v.mu.Unlock()
	if v.roots != nil {
		return v.roots, nil
	}
	if v.load == nil {
		return nil, errors.New("no Apple root CA configured")
	}
	pool, err := v.load(ctx)
	if err != nil {
		return nil, err
	}
	v.roots = pool
	return pool, nil
}

func loadAppleRoot(ctx context.Context, path, cacheDir string) (*x509.Certificate, error) {
	if path != "" {
		b, err := os.ReadFile(path)
		if err != nil {
			return nil, fmt.Errorf("read APPLE_ROOT_CA_PATH: %w", err)
		}
		return ParseCertificate(b)
	}
	cache := filepath.Join(cacheDir, "AppleRootCA-G3.cer")
	if b, err := os.ReadFile(cache); err == nil {
		if c, err := ParseCertificate(b); err == nil {
			return c, nil
		}
	}
	ctx, cancel := context.WithTimeout(ctx, 15*time.Second)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, AppleRootCAG3URL, nil)
	if err != nil {
		return nil, err
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		return nil, fmt.Errorf("download Apple root CA: %w", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("download Apple root CA: status %d", resp.StatusCode)
	}
	b, err := io.ReadAll(io.LimitReader(resp.Body, 64<<10))
	if err != nil {
		return nil, err
	}
	c, err := ParseCertificate(b)
	if err != nil {
		return nil, err
	}
	if c.Subject.CommonName != "Apple Root CA - G3" || c.CheckSignatureFrom(c) != nil {
		return nil, errors.New("downloaded certificate is not the self-signed Apple Root CA - G3")
	}
	if err := os.MkdirAll(cacheDir, 0o750); err == nil {
		_ = os.WriteFile(cache, b, 0o640)
	}
	return c, nil
}

// ParseCertificate parses a PEM or DER certificate.
func ParseCertificate(b []byte) (*x509.Certificate, error) {
	if blk, _ := pem.Decode(b); blk != nil {
		b = blk.Bytes
	}
	return x509.ParseCertificate(bytes.TrimSpace(b))
}

// VerifyJWS checks the x5c chain and the ES256 signature of a compact JWS
// and returns the decoded payload.
func (v *AppleJWSVerifier) VerifyJWS(ctx context.Context, jws string) ([]byte, error) {
	parts := strings.Split(jws, ".")
	if len(parts) != 3 {
		return nil, fmt.Errorf("%w: malformed JWS", ErrInvalid)
	}
	hb, err := base64.RawURLEncoding.DecodeString(parts[0])
	if err != nil {
		return nil, fmt.Errorf("%w: header encoding", ErrInvalid)
	}
	var header struct {
		Alg string   `json:"alg"`
		X5c []string `json:"x5c"`
	}
	if err := json.Unmarshal(hb, &header); err != nil {
		return nil, fmt.Errorf("%w: header JSON", ErrInvalid)
	}
	if header.Alg != "ES256" || len(header.X5c) < 2 {
		return nil, fmt.Errorf("%w: unexpected alg or missing x5c chain", ErrInvalid)
	}
	certs := make([]*x509.Certificate, len(header.X5c))
	for i, s := range header.X5c {
		der, err := base64.StdEncoding.DecodeString(s)
		if err != nil {
			return nil, fmt.Errorf("%w: x5c encoding", ErrInvalid)
		}
		if certs[i], err = x509.ParseCertificate(der); err != nil {
			return nil, fmt.Errorf("%w: x5c certificate: %v", ErrInvalid, err)
		}
	}
	roots, err := v.rootPool(ctx)
	if err != nil {
		return nil, err
	}
	inter := x509.NewCertPool()
	for _, c := range certs[1:] {
		inter.AddCert(c)
	}
	now := time.Now
	if v.Now != nil {
		now = v.Now
	}
	chains, err := certs[0].Verify(x509.VerifyOptions{
		Roots: roots, Intermediates: inter, CurrentTime: now(),
		KeyUsages: []x509.ExtKeyUsage{x509.ExtKeyUsageAny},
	})
	if err != nil {
		return nil, fmt.Errorf("%w: certificate chain: %v", ErrInvalid, err)
	}
	if !hasExtension(certs[0], oidAppleLeaf) || !chainHasIntermediateMarker(chains) {
		return nil, fmt.Errorf("%w: not an App Store signing certificate", ErrInvalid)
	}
	pub, ok := certs[0].PublicKey.(*ecdsa.PublicKey)
	if !ok {
		return nil, fmt.Errorf("%w: leaf key is not ECDSA", ErrInvalid)
	}
	sig, err := base64.RawURLEncoding.DecodeString(parts[2])
	if err != nil || len(sig) != 64 {
		return nil, fmt.Errorf("%w: signature encoding", ErrInvalid)
	}
	digest := sha256.Sum256([]byte(parts[0] + "." + parts[1]))
	r, s := new(big.Int).SetBytes(sig[:32]), new(big.Int).SetBytes(sig[32:])
	if !ecdsa.Verify(pub, digest[:], r, s) {
		return nil, fmt.Errorf("%w: bad signature", ErrInvalid)
	}
	payload, err := base64.RawURLEncoding.DecodeString(parts[1])
	if err != nil {
		return nil, fmt.Errorf("%w: payload encoding", ErrInvalid)
	}
	return payload, nil
}

func hasExtension(c *x509.Certificate, oid asn1.ObjectIdentifier) bool {
	for _, e := range c.Extensions {
		if e.Id.Equal(oid) {
			return true
		}
	}
	return false
}

func chainHasIntermediateMarker(chains [][]*x509.Certificate) bool {
	for _, ch := range chains {
		if len(ch) >= 3 && hasExtension(ch[1], oidAppleIntermediate) {
			return true
		}
	}
	return false
}

type appleTransactionPayload struct {
	TransactionID         string `json:"transactionId"`
	OriginalTransactionID string `json:"originalTransactionId"`
	BundleID              string `json:"bundleId"`
	ProductID             string `json:"productId"`
	PurchaseDate          int64  `json:"purchaseDate"`
	ExpiresDate           int64  `json:"expiresDate"`
	Type                  string `json:"type"`
	AppAccountToken       string `json:"appAccountToken"`
	RevocationDate        int64  `json:"revocationDate"`
	Environment           string `json:"environment"`
}

// VerifyTransaction implements AppleVerifier.
func (v *AppleJWSVerifier) VerifyTransaction(ctx context.Context, signed string) (*Transaction, error) {
	payload, err := v.VerifyJWS(ctx, signed)
	if err != nil {
		return nil, err
	}
	var p appleTransactionPayload
	if err := json.Unmarshal(payload, &p); err != nil {
		return nil, fmt.Errorf("%w: transaction JSON", ErrInvalid)
	}
	if !v.bundleAllowed(p.BundleID) {
		return nil, fmt.Errorf("%w: bundle id %q not allowed", ErrInvalid, p.BundleID)
	}
	if p.TransactionID == "" || p.ProductID == "" {
		return nil, fmt.Errorf("%w: missing transaction fields", ErrInvalid)
	}
	t := &Transaction{
		Store:                 "apple",
		TransactionID:         p.TransactionID,
		OriginalTransactionID: p.OriginalTransactionID,
		ProductID:             p.ProductID,
		Subscription:          p.Type == "Auto-Renewable Subscription",
		PurchasedAt:           msTime(p.PurchaseDate),
		AccountToken:          strings.ToLower(p.AppAccountToken),
		Environment:           p.Environment,
	}
	if p.ExpiresDate > 0 {
		e := msTime(p.ExpiresDate)
		t.ExpiresAt = &e
	}
	if p.RevocationDate > 0 {
		r := msTime(p.RevocationDate)
		t.Revoked, t.RevokedAt = true, &r
	}
	return t, nil
}

// VerifyNotification implements AppleVerifier.
func (v *AppleJWSVerifier) VerifyNotification(ctx context.Context, signedPayload string) (*AppleNotification, error) {
	payload, err := v.VerifyJWS(ctx, signedPayload)
	if err != nil {
		return nil, err
	}
	var p struct {
		NotificationType string `json:"notificationType"`
		Subtype          string `json:"subtype"`
		NotificationUUID string `json:"notificationUUID"`
		Data             struct {
			BundleID              string `json:"bundleId"`
			Environment           string `json:"environment"`
			SignedTransactionInfo string `json:"signedTransactionInfo"`
		} `json:"data"`
	}
	if err := json.Unmarshal(payload, &p); err != nil {
		return nil, fmt.Errorf("%w: notification JSON", ErrInvalid)
	}
	if p.Data.BundleID != "" && !v.bundleAllowed(p.Data.BundleID) {
		return nil, fmt.Errorf("%w: bundle id %q not allowed", ErrInvalid, p.Data.BundleID)
	}
	n := &AppleNotification{UUID: p.NotificationUUID, Type: p.NotificationType, Subtype: p.Subtype, Environment: p.Data.Environment}
	if p.Data.SignedTransactionInfo != "" {
		if n.Transaction, err = v.VerifyTransaction(ctx, p.Data.SignedTransactionInfo); err != nil {
			return nil, err
		}
	}
	return n, nil
}

func (v *AppleJWSVerifier) bundleAllowed(id string) bool {
	for _, b := range v.BundleIDs {
		if b == id {
			return true
		}
	}
	return false
}
