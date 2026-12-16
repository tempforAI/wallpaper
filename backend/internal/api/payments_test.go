package api_test

import (
	"encoding/base64"
	"encoding/json"
	"testing"
	"time"

	"github.com/tempforAI/wallpaper/backend/internal/payments"
	"github.com/tempforAI/wallpaper/backend/internal/testutil"
)

type earnings struct {
	Currency     string `json:"currency"`
	PendingCents int64  `json:"pending_cents"`
	PaidCents    int64  `json:"paid_cents"`
	Entries      struct {
		Items []struct {
			Source           string `json:"source"`
			GrossCents       int64  `json:"gross_cents"`
			StoreFeeCents    int64  `json:"store_fee_cents"`
			PlatformFeeCents int64  `json:"platform_fee_cents"`
			CreatorCents     int64  `json:"creator_cents"`
			Status           string `json:"status"`
		} `json:"items"`
	} `json:"entries"`
}

func getEarnings(t *testing.T, e *testutil.Env, token string) earnings {
	t.Helper()
	var out earnings
	e.Must(200, "GET", "/v1/creator/earnings", token, nil).JSON(t, &out)
	return out
}

func TestApplePurchasesLedgerAndRefund(t *testing.T) {
	e := testutil.NewEnv(t, nil)
	creator := e.Register("creator@example.com", "Creator")
	buyer := e.Register("buyer@example.com", "Buyer")
	other := e.Register("other@example.com", "Other")
	paid := e.Publish(creator.Token, map[string]any{"access": "paid", "price_tier": "tier1"})
	e.Approve(paid)

	products := e.Must(200, "GET", "/v1/store/products", "", nil).Map(t)
	if products["mock_enabled"] != true || len(products["memberships"].([]any)) != 2 || len(products["tiers"].([]any)) != 3 {
		t.Fatalf("products: %v", products)
	}

	now := time.Now()
	tx := e.AppleCA.Sign(t, testutil.AppleTransaction(testutil.BundleID, "com.tempforai.wallpaper.tier1", "1000001", "1000001", buyer.ID, now, nil))

	// Another account cannot redeem a transaction bound to the buyer.
	if r := e.Do("POST", "/v1/purchases/apple", other.Token, map[string]any{"signed_transaction": tx, "wallpaper_id": paid}); r.Status != 403 {
		t.Fatalf("foreign appAccountToken: %d %s", r.Status, r.Body)
	}
	r := e.Must(200, "POST", "/v1/purchases/apple", buyer.Token, map[string]any{"signed_transaction": tx, "wallpaper_id": paid}).Map(t)
	p := r["purchase"].(map[string]any)
	if p["store"] != "apple" || p["kind"] != "wallpaper" || p["wallpaper_id"] != paid || p["amount_cents"] != float64(600) || p["status"] != "active" {
		t.Fatalf("purchase: %v", p)
	}
	// Idempotent per transaction id.
	r2 := e.Must(200, "POST", "/v1/purchases/apple", buyer.Token, map[string]any{"signed_transaction": tx, "wallpaper_id": paid}).Map(t)
	if r2["purchase"].(map[string]any)["id"] != p["id"] {
		t.Fatal("duplicate transaction created a new purchase")
	}

	// Ledger: 600 gross, 30% store = 180, 30% of 420 = 126 platform, 294 creator.
	ea := getEarnings(t, e, creator.Token)
	if ea.PendingCents != 294 || len(ea.Entries.Items) != 1 {
		t.Fatalf("earnings: %+v", ea)
	}
	en := ea.Entries.Items[0]
	if en.Source != "sale" || en.GrossCents != 600 || en.StoreFeeCents != 180 || en.PlatformFeeCents != 126 || en.CreatorCents != 294 {
		t.Fatalf("ledger entry: %+v", en)
	}

	// Verification failures: wrong bundle, untrusted chain, tampered payload.
	badBundle := e.AppleCA.Sign(t, testutil.AppleTransaction("com.evil.app", "com.tempforai.wallpaper.tier1", "1000002", "1000002", "", now, nil))
	otherCA := testutil.NewAppleStoreCA(t, true).Sign(t, testutil.AppleTransaction(testutil.BundleID, "com.tempforai.wallpaper.tier1", "1000003", "1000003", "", now, nil))
	tampered := tx[:len(tx)-10] + "AAAAAAAAAA"
	for name, jws := range map[string]string{"bundle": badBundle, "chain": otherCA, "signature": tampered, "garbage": "a.b.c"} {
		if r := e.Do("POST", "/v1/purchases/apple", buyer.Token, map[string]any{"signed_transaction": jws, "wallpaper_id": paid}); r.Status != 400 {
			t.Fatalf("%s: accepted with %d %s", name, r.Status, r.Body)
		}
	}

	// Membership subscription via Apple sets the store's expiry.
	exp := now.Add(30 * 24 * time.Hour).Truncate(time.Millisecond)
	sub := e.AppleCA.Sign(t, testutil.AppleTransaction(testutil.BundleID, "com.tempforai.wallpaper.member.monthly", "2000001", "2000000", buyer.ID, now, &exp))
	mr := e.Must(200, "POST", "/v1/purchases/apple", buyer.Token, map[string]any{"signed_transaction": sub}).Map(t)
	mem := mr["me"].(map[string]any)["membership"].(map[string]any)
	if mem["active"] != true || mem["product_id"] != "com.tempforai.wallpaper.member.monthly" {
		t.Fatalf("membership: %v", mem)
	}
	if got, _ := time.Parse(time.RFC3339Nano, mem["expires_at"].(string)); !got.Equal(exp) {
		t.Fatalf("expiry %v != %v", got, exp)
	}

	// Renewal via App Store Server Notification (no appAccountToken: the
	// user is found through the original transaction id).
	exp2 := exp.Add(30 * 24 * time.Hour)
	renewTx := testutil.AppleTransaction(testutil.BundleID, "com.tempforai.wallpaper.member.monthly", "2000002", "2000000", "", now, &exp2)
	notif := func(typ, uuid string, txPayload map[string]any) string {
		return e.AppleCA.Sign(t, map[string]any{
			"notificationType": typ, "notificationUUID": uuid,
			"data": map[string]any{"bundleId": testutil.BundleID, "environment": "Sandbox", "signedTransactionInfo": e.AppleCA.Sign(t, txPayload)},
		})
	}
	e.Must(200, "POST", "/v1/webhooks/apple", "", map[string]string{"signedPayload": notif("DID_RENEW", "n-1", renewTx)})
	e.Must(200, "POST", "/v1/webhooks/apple", "", map[string]string{"signedPayload": notif("DID_RENEW", "n-1", renewTx)}) // duplicate delivery
	me := e.Must(200, "GET", "/v1/me", buyer.Token, nil).Map(t)
	if got, _ := time.Parse(time.RFC3339Nano, me["membership"].(map[string]any)["expires_at"].(string)); !got.Equal(exp2) {
		t.Fatalf("renewal expiry %v != %v", got, exp2)
	}
	if n := testutil.Scalar[int](e, `SELECT count(*) FROM purchases WHERE kind = 'membership'`); n != 2 {
		t.Fatalf("membership purchases: %d", n)
	}
	e.Must(400, "POST", "/v1/webhooks/apple", "", map[string]string{"signedPayload": "x.y.z"})

	// Refund of the wallpaper: purchase refunded, ownership revoked, ledger reversed.
	refundTx := testutil.AppleTransaction(testutil.BundleID, "com.tempforai.wallpaper.tier1", "1000001", "1000001", buyer.ID, now, nil)
	refundTx["revocationDate"] = time.Now().UnixMilli()
	e.Must(200, "POST", "/v1/webhooks/apple", "", map[string]string{"signedPayload": notif("REFUND", "n-2", refundTx)})
	v := e.Must(200, "GET", "/v1/wallpapers/"+paid, buyer.Token, nil).Map(t)["viewer"].(map[string]any)
	if v["owned"] != false || v["entitled"] != false {
		t.Fatalf("after refund: %v", v)
	}
	ea = getEarnings(t, e, creator.Token)
	if ea.PendingCents != 0 || len(ea.Entries.Items) != 2 || ea.Entries.Items[0].Source != "refund" || ea.Entries.Items[0].CreatorCents != -294 {
		t.Fatalf("earnings after refund: %+v", ea)
	}

	// Refund of the membership revokes it down to the remaining purchase.
	refundSub := testutil.AppleTransaction(testutil.BundleID, "com.tempforai.wallpaper.member.monthly", "2000002", "2000000", "", now, &exp2)
	e.Must(200, "POST", "/v1/webhooks/apple", "", map[string]string{"signedPayload": notif("REFUND", "n-3", refundSub)})
	me = e.Must(200, "GET", "/v1/me", buyer.Token, nil).Map(t)
	if got, _ := time.Parse(time.RFC3339Nano, me["membership"].(map[string]any)["expires_at"].(string)); !got.Equal(exp) {
		t.Fatalf("membership after refund %v != %v", got, exp)
	}
	refundFirst := testutil.AppleTransaction(testutil.BundleID, "com.tempforai.wallpaper.member.monthly", "2000001", "2000000", "", now, &exp)
	e.Must(200, "POST", "/v1/webhooks/apple", "", map[string]string{"signedPayload": notif("REFUND", "n-4", refundFirst)})
	me = e.Must(200, "GET", "/v1/me", buyer.Token, nil).Map(t)
	if m := me["membership"].(map[string]any); m["active"] != false || m["expires_at"] != nil {
		t.Fatalf("membership should be revoked: %v", m)
	}
}

func TestGooglePurchasesAndRTDN(t *testing.T) {
	e := testutil.NewEnv(t, map[string]string{"GOOGLE_PACKAGE_NAME": "com.tempforai.wallpaper", "GOOGLE_RTDN_TOKEN": "s3cret"})
	creator := e.Register("creator@example.com", "Creator")
	buyer := e.Register("buyer@example.com", "Buyer")
	paid := e.Publish(creator.Token, map[string]any{"access": "paid", "price_tier": "tier3"})
	e.Approve(paid)

	e.Google.SetProduct("wallpaper_tier3", "tok-1", &payments.Transaction{
		Store: "google", TransactionID: "GPA.1111", PurchaseToken: "tok-1", ProductID: "wallpaper_tier3",
		PurchasedAt: time.Now(), AccountToken: buyer.ID,
	})
	e.Must(400, "POST", "/v1/purchases/google", buyer.Token, map[string]any{"product_id": "wallpaper_tier3", "purchase_token": "unknown", "wallpaper_id": paid})
	r := e.Must(200, "POST", "/v1/purchases/google", buyer.Token, map[string]any{"product_id": "wallpaper_tier3", "purchase_token": "tok-1", "wallpaper_id": paid}).Map(t)
	if r["purchase"].(map[string]any)["amount_cents"] != float64(3000) {
		t.Fatalf("google purchase: %v", r)
	}
	// 3000: store 900, platform 630, creator 1470.
	if ea := getEarnings(t, e, creator.Token); ea.PendingCents != 1470 {
		t.Fatalf("earnings: %+v", ea)
	}

	// Subscription.
	exp := time.Now().Add(30 * 24 * time.Hour).UTC().Truncate(time.Second)
	e.Google.SetSubscription("sub-tok", &payments.Transaction{
		Store: "google", TransactionID: "GPA.2222", OriginalTransactionID: "sub-tok", PurchaseToken: "sub-tok",
		ProductID: "member_monthly", Subscription: true, PurchasedAt: time.Now(), ExpiresAt: &exp, AccountToken: buyer.ID,
	})
	e.Must(400, "POST", "/v1/purchases/google", buyer.Token, map[string]any{"product_id": "member_yearly", "purchase_token": "sub-tok", "subscription": true})
	m := e.Must(200, "POST", "/v1/purchases/google", buyer.Token, map[string]any{"product_id": "member_monthly", "purchase_token": "sub-tok", "subscription": true}).Map(t)
	if m["me"].(map[string]any)["membership"].(map[string]any)["active"] != true {
		t.Fatalf("google membership: %v", m)
	}

	push := func(id string, payload map[string]any) map[string]any {
		raw, _ := json.Marshal(payload)
		return map[string]any{"message": map[string]any{"data": base64.StdEncoding.EncodeToString(raw), "messageId": id}, "subscription": "projects/x/subscriptions/y"}
	}
	e.Must(401, "POST", "/v1/webhooks/google", "", push("m0", map[string]any{"packageName": "com.tempforai.wallpaper"}))

	// Renewal: Google now reports a new order id and a later expiry.
	exp2 := exp.Add(30 * 24 * time.Hour)
	e.Google.SetSubscription("sub-tok", &payments.Transaction{
		Store: "google", TransactionID: "GPA.2222..0", OriginalTransactionID: "sub-tok", PurchaseToken: "sub-tok",
		ProductID: "member_monthly", Subscription: true, PurchasedAt: time.Now(), ExpiresAt: &exp2,
	})
	e.Must(200, "POST", "/v1/webhooks/google?token=s3cret", "", push("m1", map[string]any{
		"packageName":              "com.tempforai.wallpaper",
		"subscriptionNotification": map[string]any{"notificationType": payments.GoogleSubRenewed, "purchaseToken": "sub-tok", "subscriptionId": "member_monthly"},
	}))
	me := e.Must(200, "GET", "/v1/me", buyer.Token, nil).Map(t)
	if got, _ := time.Parse(time.RFC3339Nano, me["membership"].(map[string]any)["expires_at"].(string)); !got.Equal(exp2) {
		t.Fatalf("renewed expiry %v != %v", got, exp2)
	}

	// Voided one-time purchase -> refund + ledger reversal.
	e.Must(200, "POST", "/v1/webhooks/google?token=s3cret", "", push("m2", map[string]any{
		"packageName":                "com.tempforai.wallpaper",
		"voidedPurchaseNotification": map[string]any{"purchaseToken": "tok-1", "orderId": "GPA.1111", "productType": 2},
	}))
	if ea := getEarnings(t, e, creator.Token); ea.PendingCents != 0 {
		t.Fatalf("earnings after void: %+v", ea)
	}
	if n := testutil.Scalar[string](e, `SELECT status FROM purchases WHERE transaction_id = 'GPA.1111'`); n != "refunded" {
		t.Fatalf("purchase status: %s", n)
	}
	e.Must(200, "POST", "/v1/webhooks/google?token=s3cret", "", push("m3", map[string]any{
		"packageName": "com.tempforai.wallpaper", "testNotification": map[string]any{"version": "1.0"},
	}))
}

func TestMockPaymentsDisabled(t *testing.T) {
	e := testutil.NewEnv(t, map[string]string{"PAYMENTS_MOCK": "false"})
	u := e.Register("u@example.com", "U")
	if r := e.Do("POST", "/v1/purchases/mock", u.Token, map[string]any{"product_id": "monthly"}); r.Status != 403 {
		t.Fatalf("mock purchase allowed: %d", r.Status)
	}
	if e.Must(200, "GET", "/v1/store/products", "", nil).Map(t)["mock_enabled"] != false {
		t.Fatal("mock_enabled should be false")
	}
}

func TestMembershipPoolSettlement(t *testing.T) {
	e := testutil.NewEnv(t, nil)
	admin := e.Admin("admin@example.com")
	c1 := e.Register("c1@example.com", "C1")
	c2 := e.Register("c2@example.com", "C2")
	m1 := e.Register("m1@example.com", "M1")
	m2 := e.Register("m2@example.com", "M2")
	w1 := e.Publish(c1.Token, map[string]any{"access": "membership"})
	w2 := e.Publish(c2.Token, map[string]any{"access": "membership"})
	w3 := e.Publish(c2.Token, map[string]any{"access": "membership"})
	for _, id := range []string{w1, w2, w3} {
		e.Approve(id)
	}
	e.Must(200, "POST", "/v1/purchases/mock", m1.Token, map[string]any{"product_id": "monthly"})
	e.Must(200, "POST", "/v1/purchases/mock", m2.Token, map[string]any{"product_id": "yearly"})
	// m1 downloads w1 twice (counted once) and w2; m2 downloads w2 and w3.
	for _, d := range []struct {
		tok, id string
	}{{m1.Token, w1}, {m1.Token, w1}, {m1.Token, w2}, {m2.Token, w2}, {m2.Token, w3}} {
		e.Must(200, "POST", "/v1/wallpapers/"+d.id+"/download", d.tok, map[string]string{"platform": "ios"})
	}
	// Move everything into last month.
	now := time.Now().UTC()
	lastMonth := time.Date(now.Year(), now.Month(), 1, 0, 0, 0, 0, time.UTC).AddDate(0, -1, 0)
	at := lastMonth.Add(48 * time.Hour)
	e.Exec(`UPDATE purchases SET purchased_at = $1`, at)
	e.Exec(`UPDATE downloads SET created_at = $1`, at)
	month := lastMonth.Format("2006-01")

	e.Must(400, "POST", "/v1/admin/payouts/membership-pool", admin.Token, map[string]string{"month": now.Format("2006-01")}) // not ended
	e.Must(400, "POST", "/v1/admin/payouts/membership-pool", admin.Token, map[string]string{"month": "2026-13"})
	e.Must(403, "POST", "/v1/admin/payouts/membership-pool", c1.Token, map[string]string{"month": month})

	var res struct {
		GrossCents       int64 `json:"gross_cents"`
		StoreFeeCents    int64 `json:"store_fee_cents"`
		PlatformFeeCents int64 `json:"platform_fee_cents"`
		PoolCents        int64 `json:"pool_cents"`
		MemberDownloads  int64 `json:"member_downloads"`
		Shares           []struct {
			CreatorID    string `json:"creator_id"`
			CreatorCents int64  `json:"creator_cents"`
		} `json:"shares"`
	}
	e.Must(200, "POST", "/v1/admin/payouts/membership-pool", admin.Token, map[string]string{"month": month}).JSON(t, &res)

	// Gross 1200 + 9800 = 11000; store 3300; net 7700; platform 2310; pool 5390.
	// Distinct member downloads: c1 = 1, c2 = 3 -> 1347.5 / 4042.5 -> 1348 + 4042.
	if res.GrossCents != 11000 || res.StoreFeeCents != 3300 || res.PlatformFeeCents != 2310 || res.PoolCents != 5390 || res.MemberDownloads != 4 {
		t.Fatalf("settlement totals: %+v", res)
	}
	shares := map[string]int64{}
	for _, s := range res.Shares {
		shares[s.CreatorID] = s.CreatorCents
	}
	if shares[c1.ID]+shares[c2.ID] != 5390 || shares[c2.ID] < 4042 || shares[c2.ID] > 4043 {
		t.Fatalf("shares: %v", shares)
	}
	// Idempotent.
	again := e.Must(200, "POST", "/v1/admin/payouts/membership-pool", admin.Token, map[string]string{"month": month}).Map(t)
	if again["already_settled"] != true || testutil.Scalar[int](e, `SELECT count(*) FROM ledger_entries WHERE source = 'membership_pool'`) != 2 {
		t.Fatalf("second settlement not idempotent: %v", again)
	}
	if ea := getEarnings(t, e, c2.Token); ea.PendingCents != shares[c2.ID] || ea.Entries.Items[0].Source != "membership_pool" {
		t.Fatalf("c2 earnings: %+v", ea)
	}

	// Mark paid.
	e.Must(400, "POST", "/v1/admin/payouts/mark-paid", admin.Token, map[string]string{"creator_id": "nope"})
	pay := e.Must(200, "POST", "/v1/admin/payouts/mark-paid", admin.Token, map[string]string{"creator_id": c2.ID}).Map(t)
	if int64(pay["amount_cents"].(float64)) != shares[c2.ID] {
		t.Fatalf("payout: %v", pay)
	}
	if ea := getEarnings(t, e, c2.Token); ea.PendingCents != 0 || ea.PaidCents != shares[c2.ID] {
		t.Fatalf("after payout: %+v", ea)
	}
	e.Must(409, "POST", "/v1/admin/payouts/mark-paid", admin.Token, map[string]string{"creator_id": c2.ID})
	var balances struct {
		Items []map[string]any `json:"items"`
	}
	e.Must(200, "GET", "/v1/admin/payouts", admin.Token, nil).JSON(t, &balances)
	if len(balances.Items) != 2 {
		t.Fatalf("balances: %v", balances)
	}
	e.Must(200, "GET", "/v1/admin/dashboard", admin.Token, nil)
}
