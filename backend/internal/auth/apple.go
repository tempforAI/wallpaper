package auth

import (
	"context"
	"crypto/rsa"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math/big"
	"net/http"
	"sync"
	"time"

	"github.com/golang-jwt/jwt/v5"
)

// AppleIssuer is the iss of Sign in with Apple identity tokens.
const AppleIssuer = "https://appleid.apple.com"

// AppleKeysURL is Apple's JWKS endpoint.
const AppleKeysURL = "https://appleid.apple.com/auth/keys"

// AppleIdentity is the verified content of an identity token.
type AppleIdentity struct {
	Subject       string
	Email         string
	EmailVerified bool
}

// AppleIDVerifier verifies Sign in with Apple identity tokens (RS256) against
// Apple's JWKS, cached and refreshed on unknown key ids.
type AppleIDVerifier struct {
	KeysURL   string
	Audiences []string
	Client    *http.Client
	CacheTTL  time.Duration

	mu        sync.Mutex
	keys      map[string]*rsa.PublicKey
	fetchedAt time.Time
}

// NewAppleIDVerifier creates a verifier for the given bundle ids / service ids.
func NewAppleIDVerifier(audiences []string) *AppleIDVerifier {
	return &AppleIDVerifier{
		KeysURL:   AppleKeysURL,
		Audiences: audiences,
		Client:    &http.Client{Timeout: 10 * time.Second},
		CacheTTL:  24 * time.Hour,
	}
}

// ErrAppleToken is returned for tokens that fail verification.
var ErrAppleToken = errors.New("invalid Apple identity token")

// Verify validates the token's signature, issuer, audience and expiry.
func (v *AppleIDVerifier) Verify(ctx context.Context, token string) (*AppleIdentity, error) {
	if len(v.Audiences) == 0 {
		return nil, fmt.Errorf("%w: APPLE_BUNDLE_IDS is not configured", ErrAppleToken)
	}
	type claims struct {
		jwt.RegisteredClaims
		Email         string `json:"email"`
		EmailVerified any    `json:"email_verified"` // bool or "true"
	}
	var c claims
	_, err := jwt.ParseWithClaims(token, &c, func(t *jwt.Token) (any, error) {
		kid, _ := t.Header["kid"].(string)
		return v.key(ctx, kid)
	},
		jwt.WithValidMethods([]string{"RS256"}),
		jwt.WithIssuer(AppleIssuer),
		jwt.WithExpirationRequired(),
		jwt.WithLeeway(time.Minute),
	)
	if err != nil {
		return nil, fmt.Errorf("%w: %v", ErrAppleToken, err)
	}
	audOK := false
	for _, a := range c.Audience {
		for _, allowed := range v.Audiences {
			if a == allowed {
				audOK = true
			}
		}
	}
	if !audOK || c.Subject == "" {
		return nil, fmt.Errorf("%w: audience not allowed", ErrAppleToken)
	}
	verified := c.EmailVerified == true || c.EmailVerified == "true"
	return &AppleIdentity{Subject: c.Subject, Email: c.Email, EmailVerified: verified}, nil
}

func (v *AppleIDVerifier) key(ctx context.Context, kid string) (*rsa.PublicKey, error) {
	v.mu.Lock()
	defer v.mu.Unlock()
	fresh := time.Since(v.fetchedAt) < v.CacheTTL
	if k, ok := v.keys[kid]; ok && fresh {
		return k, nil
	}
	// Refetch when stale, or on an unknown kid (at most once a minute).
	if !fresh || time.Since(v.fetchedAt) > time.Minute {
		if err := v.fetch(ctx); err != nil {
			if k, ok := v.keys[kid]; ok {
				return k, nil // serve stale keys if Apple is unreachable
			}
			return nil, err
		}
	}
	if k, ok := v.keys[kid]; ok {
		return k, nil
	}
	return nil, fmt.Errorf("unknown key id %q", kid)
}

func (v *AppleIDVerifier) fetch(ctx context.Context) error {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, v.KeysURL, nil)
	if err != nil {
		return err
	}
	resp, err := v.Client.Do(req)
	if err != nil {
		return fmt.Errorf("fetch Apple keys: %w", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("fetch Apple keys: status %d", resp.StatusCode)
	}
	keys, err := ParseRSAJWKS(io.LimitReader(resp.Body, 1<<20))
	if err != nil {
		return err
	}
	v.keys = keys
	v.fetchedAt = time.Now()
	return nil
}

// ParseRSAJWKS parses a JSON Web Key Set, keeping RSA keys by kid.
func ParseRSAJWKS(r io.Reader) (map[string]*rsa.PublicKey, error) {
	var set struct {
		Keys []struct {
			Kty string `json:"kty"`
			Kid string `json:"kid"`
			N   string `json:"n"`
			E   string `json:"e"`
		} `json:"keys"`
	}
	if err := json.NewDecoder(r).Decode(&set); err != nil {
		return nil, fmt.Errorf("parse JWKS: %w", err)
	}
	out := map[string]*rsa.PublicKey{}
	for _, k := range set.Keys {
		if k.Kty != "RSA" {
			continue
		}
		n, err1 := base64.RawURLEncoding.DecodeString(k.N)
		e, err2 := base64.RawURLEncoding.DecodeString(k.E)
		if err1 != nil || err2 != nil || len(e) > 4 {
			continue
		}
		out[k.Kid] = &rsa.PublicKey{N: new(big.Int).SetBytes(n), E: int(new(big.Int).SetBytes(e).Int64())}
	}
	if len(out) == 0 {
		return nil, errors.New("JWKS contains no RSA keys")
	}
	return out, nil
}
