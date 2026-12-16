// Package payments verifies App Store and Google Play purchases. The rest of
// the backend only sees the store-neutral Transaction type.
package payments

import (
	"context"
	"errors"
	"time"
)

// Transaction is a verified store transaction.
type Transaction struct {
	Store                 string // apple | google | mock
	TransactionID         string // unique per charge (Apple transactionId, Google orderId)
	OriginalTransactionID string // subscription chain id (Apple originalTransactionId, Google purchase token)
	PurchaseToken         string // Google purchase token
	ProductID             string
	Subscription          bool
	PurchasedAt           time.Time
	ExpiresAt             *time.Time
	Revoked               bool // refunded / revoked by the store
	RevokedAt             *time.Time
	AccountToken          string // Apple appAccountToken / Google obfuscatedExternalAccountId
	Environment           string // Production | Sandbox | Test
	Pending               bool   // Google: payment not completed yet
}

// AppleNotification is a verified App Store Server Notification V2.
type AppleNotification struct {
	UUID        string
	Type        string // SUBSCRIBED, DID_RENEW, EXPIRED, REFUND, REVOKE, ...
	Subtype     string
	Environment string
	Transaction *Transaction // nil for notifications without a transaction (e.g. TEST)
}

// AppleVerifier verifies StoreKit 2 signed transactions and notifications.
type AppleVerifier interface {
	VerifyTransaction(ctx context.Context, signedTransaction string) (*Transaction, error)
	VerifyNotification(ctx context.Context, signedPayload string) (*AppleNotification, error)
}

// GoogleVerifier fetches purchase state from the Google Play Developer API.
type GoogleVerifier interface {
	Product(ctx context.Context, productID, purchaseToken string) (*Transaction, error)
	Subscription(ctx context.Context, purchaseToken string) (*Transaction, error)
}

// ErrInvalid marks a purchase that failed verification (client error).
var ErrInvalid = errors.New("invalid purchase")

// ErrNotConfigured is returned when a store is not configured.
var ErrNotConfigured = errors.New("store not configured")

// Unconfigured implements both verifiers and always fails. Used when a store
// has no credentials configured.
type Unconfigured struct{}

// VerifyTransaction implements AppleVerifier.
func (Unconfigured) VerifyTransaction(context.Context, string) (*Transaction, error) {
	return nil, ErrNotConfigured
}

// VerifyNotification implements AppleVerifier.
func (Unconfigured) VerifyNotification(context.Context, string) (*AppleNotification, error) {
	return nil, ErrNotConfigured
}

// Product implements GoogleVerifier.
func (Unconfigured) Product(context.Context, string, string) (*Transaction, error) {
	return nil, ErrNotConfigured
}

// Subscription implements GoogleVerifier.
func (Unconfigured) Subscription(context.Context, string) (*Transaction, error) {
	return nil, ErrNotConfigured
}

func msTime(ms int64) time.Time { return time.UnixMilli(ms).UTC() }
