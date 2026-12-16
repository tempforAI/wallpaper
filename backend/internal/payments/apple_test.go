package payments_test

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"strings"
	"testing"
	"time"

	"github.com/tempforAI/wallpaper/backend/internal/payments"
	"github.com/tempforAI/wallpaper/backend/internal/testutil"
)

const bundle = "com.example.app"

func TestAppleJWSVerification(t *testing.T) {
	ca := testutil.NewAppleStoreCA(t, true)
	v := payments.NewAppleJWSVerifier(ca.RootPool, []string{bundle})
	ctx := context.Background()
	exp := time.Now().Add(time.Hour)
	good := ca.Sign(t, testutil.AppleTransaction(bundle, "p1", "42", "40", "A1B2C3D4-0000-4000-8000-000000000000", time.Now(), &exp))

	tx, err := v.VerifyTransaction(ctx, good)
	if err != nil {
		t.Fatal(err)
	}
	if tx.TransactionID != "42" || tx.OriginalTransactionID != "40" || !tx.Subscription || tx.ExpiresAt == nil ||
		tx.AccountToken != "a1b2c3d4-0000-4000-8000-000000000000" {
		t.Fatalf("transaction: %+v", tx)
	}

	noMarkers := testutil.NewAppleStoreCA(t, false)
	otherRoot := testutil.NewAppleStoreCA(t, true)
	parts := strings.Split(good, ".")
	header, _ := base64.RawURLEncoding.DecodeString(parts[0])
	var h map[string]any
	_ = json.Unmarshal(header, &h)
	h["x5c"] = h["x5c"].([]any)[:1]
	leafOnly, _ := json.Marshal(h)
	h["alg"] = "none"
	algNone, _ := json.Marshal(h)

	cases := map[string]string{
		"wrong bundle":     ca.Sign(t, testutil.AppleTransaction("com.evil", "p1", "1", "1", "", time.Now(), nil)),
		"untrusted root":   otherRoot.Sign(t, testutil.AppleTransaction(bundle, "p1", "1", "1", "", time.Now(), nil)),
		"tampered payload": parts[0] + "." + base64.RawURLEncoding.EncodeToString([]byte(`{"transactionId":"9","productId":"p1","bundleId":"`+bundle+`"}`)) + "." + parts[2],
		"bad signature":    parts[0] + "." + parts[1] + "." + base64.RawURLEncoding.EncodeToString(make([]byte, 64)),
		"leaf only chain":  base64.RawURLEncoding.EncodeToString(leafOnly) + "." + parts[1] + "." + parts[2],
		"alg none":         base64.RawURLEncoding.EncodeToString(algNone) + "." + parts[1] + ".",
		"malformed":        "not-a-jws",
	}
	cases["missing marker OID"] = noMarkers.Sign(t, testutil.AppleTransaction(bundle, "p1", "1", "1", "", time.Now(), nil))
	for name, jws := range cases {
		verifier := v
		if name == "missing marker OID" {
			verifier = payments.NewAppleJWSVerifier(noMarkers.RootPool, []string{bundle})
		}
		if _, err := verifier.VerifyTransaction(ctx, jws); !errors.Is(err, payments.ErrInvalid) {
			t.Errorf("%s: err = %v, want ErrInvalid", name, err)
		}
	}

	// Expired chain (verification time after the certificates' validity).
	v.Now = func() time.Time { return time.Now().AddDate(50, 0, 0) }
	if _, err := v.VerifyTransaction(ctx, good); !errors.Is(err, payments.ErrInvalid) {
		t.Errorf("expired chain accepted: %v", err)
	}
	v.Now = nil

	// Notification with nested signed transaction.
	n, err := v.VerifyNotification(ctx, ca.Sign(t, map[string]any{
		"notificationType": "REFUND", "notificationUUID": "u-1",
		"data": map[string]any{"bundleId": bundle, "signedTransactionInfo": good},
	}))
	if err != nil || n.Type != "REFUND" || n.UUID != "u-1" || n.Transaction == nil || n.Transaction.TransactionID != "42" {
		t.Fatalf("notification: %+v %v", n, err)
	}
	// A nested transaction signed by another chain is rejected.
	if _, err := v.VerifyNotification(ctx, ca.Sign(t, map[string]any{
		"notificationType": "REFUND", "notificationUUID": "u-2",
		"data": map[string]any{"bundleId": bundle, "signedTransactionInfo": otherRoot.Sign(t, testutil.AppleTransaction(bundle, "p1", "1", "1", "", time.Now(), nil))},
	})); !errors.Is(err, payments.ErrInvalid) {
		t.Fatalf("nested foreign transaction accepted: %v", err)
	}
}

func TestUnconfigured(t *testing.T) {
	var u payments.Unconfigured
	if _, err := u.VerifyTransaction(context.Background(), "x"); !errors.Is(err, payments.ErrNotConfigured) {
		t.Fatal(err)
	}
}
