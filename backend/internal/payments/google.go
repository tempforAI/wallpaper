package payments

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"strconv"
	"strings"
	"time"

	"golang.org/x/oauth2"
	"golang.org/x/oauth2/google"
)

const androidPublisherScope = "https://www.googleapis.com/auth/androidpublisher"

// GooglePlay calls the Android Publisher API v3 with a service account.
type GooglePlay struct {
	PackageName string
	Client      *http.Client // OAuth2-authorized client
	BaseURL     string       // default https://androidpublisher.googleapis.com
}

// NewGooglePlay builds the verifier from a service account JSON (the JSON
// itself, or a path to a file containing it).
func NewGooglePlay(ctx context.Context, packageName, serviceAccount string) (*GooglePlay, error) {
	raw := []byte(serviceAccount)
	if !strings.HasPrefix(strings.TrimSpace(serviceAccount), "{") {
		b, err := os.ReadFile(serviceAccount)
		if err != nil {
			return nil, fmt.Errorf("read GOOGLE_SERVICE_ACCOUNT_JSON: %w", err)
		}
		raw = b
	}
	creds, err := google.CredentialsFromJSONWithType(ctx, raw, google.ServiceAccount, androidPublisherScope)
	if err != nil {
		return nil, fmt.Errorf("google credentials: %w", err)
	}
	client := oauth2.NewClient(context.Background(), creds.TokenSource)
	client.Timeout = 20 * time.Second
	return &GooglePlay{PackageName: packageName, Client: client}, nil
}

func (g *GooglePlay) get(ctx context.Context, path string, out any) error {
	base := g.BaseURL
	if base == "" {
		base = "https://androidpublisher.googleapis.com"
	}
	u := fmt.Sprintf("%s/androidpublisher/v3/applications/%s/%s", base, url.PathEscape(g.PackageName), path)
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, u, nil)
	if err != nil {
		return err
	}
	resp, err := g.Client.Do(req)
	if err != nil {
		return fmt.Errorf("google play: %w", err)
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	switch {
	case resp.StatusCode == http.StatusNotFound || resp.StatusCode == http.StatusGone || resp.StatusCode == http.StatusBadRequest:
		return fmt.Errorf("%w: google play status %d: %s", ErrInvalid, resp.StatusCode, body)
	case resp.StatusCode/100 != 2:
		return fmt.Errorf("google play: status %d: %s", resp.StatusCode, body)
	}
	return json.Unmarshal(body, out)
}

// Product implements GoogleVerifier (purchases.products.get).
func (g *GooglePlay) Product(ctx context.Context, productID, token string) (*Transaction, error) {
	var p struct {
		PurchaseTimeMillis          string `json:"purchaseTimeMillis"`
		PurchaseState               int    `json:"purchaseState"`
		OrderID                     string `json:"orderId"`
		PurchaseType                *int   `json:"purchaseType"`
		ObfuscatedExternalAccountID string `json:"obfuscatedExternalAccountId"`
	}
	path := fmt.Sprintf("purchases/products/%s/tokens/%s", url.PathEscape(productID), url.PathEscape(token))
	if err := g.get(ctx, path, &p); err != nil {
		return nil, err
	}
	ms, _ := strconv.ParseInt(p.PurchaseTimeMillis, 10, 64)
	t := &Transaction{
		Store:         "google",
		TransactionID: p.OrderID,
		PurchaseToken: token,
		ProductID:     productID,
		PurchasedAt:   msTime(ms),
		AccountToken:  strings.ToLower(p.ObfuscatedExternalAccountID),
		Environment:   "Production",
		Pending:       p.PurchaseState == 2,
		Revoked:       p.PurchaseState == 1,
	}
	if t.TransactionID == "" { // test purchases may have no order id
		t.TransactionID = "token:" + token
	}
	if p.PurchaseType != nil && *p.PurchaseType == 0 {
		t.Environment = "Test"
	}
	if t.Revoked {
		now := time.Now().UTC()
		t.RevokedAt = &now
	}
	return t, nil
}

// Subscription implements GoogleVerifier (purchases.subscriptionsv2.get).
func (g *GooglePlay) Subscription(ctx context.Context, token string) (*Transaction, error) {
	var s struct {
		StartTime                  string    `json:"startTime"`
		SubscriptionState          string    `json:"subscriptionState"`
		LatestOrderID              string    `json:"latestOrderId"`
		TestPurchase               *struct{} `json:"testPurchase"`
		ExternalAccountIdentifiers struct {
			ObfuscatedExternalAccountID string `json:"obfuscatedExternalAccountId"`
		} `json:"externalAccountIdentifiers"`
		LineItems []struct {
			ProductID  string `json:"productId"`
			ExpiryTime string `json:"expiryTime"`
		} `json:"lineItems"`
	}
	if err := g.get(ctx, "purchases/subscriptionsv2/tokens/"+url.PathEscape(token), &s); err != nil {
		return nil, err
	}
	if len(s.LineItems) == 0 {
		return nil, fmt.Errorf("%w: subscription has no line items", ErrInvalid)
	}
	start, _ := time.Parse(time.RFC3339Nano, s.StartTime)
	t := &Transaction{
		Store:                 "google",
		TransactionID:         s.LatestOrderID,
		OriginalTransactionID: token,
		PurchaseToken:         token,
		ProductID:             s.LineItems[0].ProductID,
		Subscription:          true,
		PurchasedAt:           start.UTC(),
		AccountToken:          strings.ToLower(s.ExternalAccountIdentifiers.ObfuscatedExternalAccountID),
		Environment:           "Production",
		Pending:               s.SubscriptionState == "SUBSCRIPTION_STATE_PENDING",
	}
	if t.TransactionID == "" {
		t.TransactionID = "token:" + token
	}
	if s.TestPurchase != nil {
		t.Environment = "Test"
	}
	for _, li := range s.LineItems {
		if e, err := time.Parse(time.RFC3339Nano, li.ExpiryTime); err == nil && (t.ExpiresAt == nil || e.After(*t.ExpiresAt)) {
			e = e.UTC()
			t.ExpiresAt = &e
		}
	}
	if t.ExpiresAt == nil {
		return nil, errors.New("google play: subscription without expiry time")
	}
	return t, nil
}

// RTDN is the decoded data of a Real-time Developer Notification.
type RTDN struct {
	PackageName              string `json:"packageName"`
	EventTimeMillis          string `json:"eventTimeMillis"`
	SubscriptionNotification *struct {
		NotificationType int    `json:"notificationType"`
		PurchaseToken    string `json:"purchaseToken"`
		SubscriptionID   string `json:"subscriptionId"`
	} `json:"subscriptionNotification"`
	OneTimeProductNotification *struct {
		NotificationType int    `json:"notificationType"`
		PurchaseToken    string `json:"purchaseToken"`
		SKU              string `json:"sku"`
	} `json:"oneTimeProductNotification"`
	VoidedPurchaseNotification *struct {
		PurchaseToken string `json:"purchaseToken"`
		OrderID       string `json:"orderId"`
		ProductType   int    `json:"productType"` // 1 subscription, 2 one-time
	} `json:"voidedPurchaseNotification"`
	TestNotification *struct {
		Version string `json:"version"`
	} `json:"testNotification"`
}

// Google RTDN subscription notification types used by the backend.
const (
	GoogleSubRecovered = 1
	GoogleSubRenewed   = 2
	GoogleSubPurchased = 4
	GoogleSubRestarted = 7
	GoogleSubRevoked   = 12
	GoogleSubExpired   = 13
)
