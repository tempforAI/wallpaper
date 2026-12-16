package api

import (
	"context"
	"crypto/subtle"
	"encoding/base64"
	"encoding/json"
	"errors"
	"net/http"
	"strconv"
	"time"

	"github.com/jackc/pgx/v5"

	"github.com/tempforAI/wallpaper/backend/internal/core"
	"github.com/tempforAI/wallpaper/backend/internal/httpx"
	"github.com/tempforAI/wallpaper/backend/internal/payments"
)

func (s *Server) products(w http.ResponseWriter, r *http.Request) error {
	c := s.Cfg.Catalog
	return ok(w, map[string]any{"memberships": c.Memberships, "tiers": c.Tiers, "mock_enabled": s.Cfg.PaymentsMock})
}

// verifyError maps verifier failures to API errors.
func verifyError(err error) error {
	switch {
	case errors.Is(err, payments.ErrInvalid):
		return httpx.BadRequest("purchase verification failed: %v", err)
	case errors.Is(err, payments.ErrNotConfigured):
		return httpx.Errorf(http.StatusServiceUnavailable, "unavailable", "this store is not configured on the server")
	}
	return err
}

func (s *Server) purchaseResponse(w http.ResponseWriter, r *http.Request, p *core.Purchase) error {
	u, err := s.Svc.GetUser(r.Context(), s.DB, viewerFrom(r).ID)
	if err != nil {
		return err
	}
	return ok(w, map[string]any{"purchase": p, "me": s.Svc.MeView(r.Context(), u)})
}

func wallpaperIDArg(id *string) (*string, error) {
	if id == nil || *id == "" {
		return nil, nil
	}
	if !validUUID(*id) {
		return nil, httpx.BadRequest("invalid wallpaper_id")
	}
	return id, nil
}

func (s *Server) purchaseApple(w http.ResponseWriter, r *http.Request) error {
	v := viewerFrom(r)
	var in struct {
		SignedTransaction string  `json:"signed_transaction"`
		WallpaperID       *string `json:"wallpaper_id"`
	}
	if err := decode(w, r, &in); err != nil {
		return err
	}
	wid, err := wallpaperIDArg(in.WallpaperID)
	if err != nil {
		return err
	}
	if err := s.limitUser(v.ID, "purchase", 30, time.Minute); err != nil {
		return err
	}
	t, err := s.AppleStore.VerifyTransaction(r.Context(), in.SignedTransaction)
	if err != nil {
		return verifyError(err)
	}
	p, err := s.Svc.ApplyTransaction(r.Context(), v.ID, t, wid)
	if err != nil {
		return err
	}
	return s.purchaseResponse(w, r, p)
}

func (s *Server) purchaseGoogle(w http.ResponseWriter, r *http.Request) error {
	v := viewerFrom(r)
	var in struct {
		ProductID     string  `json:"product_id"`
		PurchaseToken string  `json:"purchase_token"`
		WallpaperID   *string `json:"wallpaper_id"`
		Subscription  bool    `json:"subscription"`
	}
	if err := decode(w, r, &in); err != nil {
		return err
	}
	if in.ProductID == "" || in.PurchaseToken == "" || len(in.PurchaseToken) > 4096 {
		return httpx.BadRequest("product_id and purchase_token are required")
	}
	wid, err := wallpaperIDArg(in.WallpaperID)
	if err != nil {
		return err
	}
	if err := s.limitUser(v.ID, "purchase", 30, time.Minute); err != nil {
		return err
	}
	var t *payments.Transaction
	if in.Subscription {
		t, err = s.Google.Subscription(r.Context(), in.PurchaseToken)
		if err == nil && t.ProductID != in.ProductID {
			return httpx.BadRequest("purchase token is for product %s", t.ProductID)
		}
	} else {
		t, err = s.Google.Product(r.Context(), in.ProductID, in.PurchaseToken)
	}
	if err != nil {
		return verifyError(err)
	}
	p, err := s.Svc.ApplyTransaction(r.Context(), v.ID, t, wid)
	if err != nil {
		return err
	}
	return s.purchaseResponse(w, r, p)
}

func (s *Server) purchaseMock(w http.ResponseWriter, r *http.Request) error {
	if !s.Cfg.PaymentsMock {
		return httpx.Forbidden("mock payments are disabled")
	}
	v := viewerFrom(r)
	var in struct {
		ProductID   string  `json:"product_id"`
		WallpaperID *string `json:"wallpaper_id"`
	}
	if err := decode(w, r, &in); err != nil {
		return err
	}
	wid, err := wallpaperIDArg(in.WallpaperID)
	if err != nil {
		return err
	}
	p, err := s.Svc.ApplyTransaction(r.Context(), v.ID, s.Svc.MockTransaction(in.ProductID), wid)
	if err != nil {
		return err
	}
	return s.purchaseResponse(w, r, p)
}

// seenEvent reports whether a webhook event was processed before.
func (s *Server) seenEvent(ctx context.Context, store, id string) (bool, error) {
	if id == "" {
		return false, nil
	}
	var seen bool
	err := s.DB.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM webhook_events WHERE store = $1 AND event_id = $2)`, store, id).Scan(&seen)
	return seen, err
}

func (s *Server) markEvent(ctx context.Context, store, id string) error {
	if id == "" {
		return nil
	}
	_, err := s.DB.Exec(ctx, `INSERT INTO webhook_events (store, event_id) VALUES ($1, $2) ON CONFLICT DO NOTHING`, store, id)
	return err
}

// applyFromStore applies a server-to-server transaction for whichever user
// it belongs to. Client errors (unknown product, foreign account) are logged
// and swallowed so the store does not retry forever.
func (s *Server) applyFromStore(ctx context.Context, t *payments.Transaction, chainID string) error {
	log := httpx.Logger(ctx)
	userID := ""
	if validUUID(t.AccountToken) {
		var exists bool
		if err := s.DB.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM users WHERE id = $1)`, t.AccountToken).Scan(&exists); err != nil {
			return err
		}
		if exists {
			userID = t.AccountToken
		}
	}
	if userID == "" && chainID != "" {
		var err error
		if userID, err = s.Svc.UserForChain(ctx, t.Store, chainID); err != nil {
			return err
		}
	}
	if userID == "" {
		log.Warn("store transaction without a known user", "store", t.Store, "transaction", t.TransactionID)
		return nil
	}
	_, err := s.Svc.ApplyTransaction(ctx, userID, t, nil)
	var apiErr *httpx.Error
	if errors.As(err, &apiErr) && apiErr.Status < 500 {
		log.Warn("store transaction not applied", "store", t.Store, "transaction", t.TransactionID, "err", err)
		return nil
	}
	return err
}

func (s *Server) webhookApple(w http.ResponseWriter, r *http.Request) error {
	var in struct {
		SignedPayload string `json:"signedPayload"`
	}
	if err := decode(w, r, &in); err != nil {
		return err
	}
	n, err := s.AppleStore.VerifyNotification(r.Context(), in.SignedPayload)
	if err != nil {
		httpx.Logger(r.Context()).Warn("rejected Apple notification", "err", err)
		return verifyError(err)
	}
	seen, err := s.seenEvent(r.Context(), "apple", n.UUID)
	if err != nil || seen {
		if err == nil {
			w.WriteHeader(http.StatusOK)
		}
		return err
	}
	log := httpx.Logger(r.Context()).With("type", n.Type, "subtype", n.Subtype, "uuid", n.UUID)
	t := n.Transaction
	switch {
	case t == nil:
		log.Info("Apple notification without transaction")
	case n.Type == "REFUND" || n.Type == "REVOKE":
		found, err := s.Svc.RefundByTransaction(r.Context(), "apple", t.TransactionID, timeOr(t.RevokedAt, s.Svc.Now()))
		if err != nil {
			return err
		}
		log.Info("Apple refund", "transaction", t.TransactionID, "found", found)
	case n.Type == "EXPIRED" || n.Type == "GRACE_PERIOD_EXPIRED":
		if err := s.Svc.ExpireChain(r.Context(), "apple", t.OriginalTransactionID); err != nil {
			return err
		}
	case n.Type == "SUBSCRIBED" || n.Type == "DID_RENEW" || n.Type == "OFFER_REDEEMED" ||
		(n.Type == "DID_CHANGE_RENEWAL_PREF" && n.Subtype == "UPGRADE"):
		if err := s.applyFromStore(r.Context(), t, t.OriginalTransactionID); err != nil {
			return err
		}
	default:
		log.Info("Apple notification ignored")
	}
	if err := s.markEvent(r.Context(), "apple", n.UUID); err != nil {
		return err
	}
	w.WriteHeader(http.StatusOK)
	return nil
}

func timeOr(t *time.Time, def time.Time) time.Time {
	if t != nil {
		return *t
	}
	return def
}

func (s *Server) webhookGoogle(w http.ResponseWriter, r *http.Request) error {
	// Fail closed: without a shared secret anyone could post fake
	// notifications (e.g. voided purchases) to this public endpoint.
	tok := s.Cfg.GoogleRTDNToken
	if tok == "" {
		return httpx.Errorf(http.StatusServiceUnavailable, "unavailable", "the Google webhook is not configured on the server")
	}
	if subtle.ConstantTimeCompare([]byte(r.URL.Query().Get("token")), []byte(tok)) != 1 {
		return httpx.ErrUnauthorized
	}
	var push struct {
		Message struct {
			Data      string `json:"data"`
			MessageID string `json:"messageId"`
		} `json:"message"`
	}
	if err := decode(w, r, &push); err != nil {
		return err
	}
	raw, err := base64.StdEncoding.DecodeString(push.Message.Data)
	if err != nil {
		return httpx.BadRequest("message.data must be base64")
	}
	var n payments.RTDN
	if err := json.Unmarshal(raw, &n); err != nil {
		return httpx.BadRequest("invalid RTDN payload")
	}
	log := httpx.Logger(r.Context()).With("message_id", push.Message.MessageID)
	if s.Cfg.GooglePackageName != "" && n.PackageName != s.Cfg.GooglePackageName {
		log.Warn("RTDN for another package", "package", n.PackageName)
		w.WriteHeader(http.StatusOK)
		return nil
	}
	seen, err := s.seenEvent(r.Context(), "google", push.Message.MessageID)
	if err != nil || seen {
		if err == nil {
			w.WriteHeader(http.StatusOK)
		}
		return err
	}
	if err := s.handleRTDN(r.Context(), &n); err != nil {
		if errors.Is(err, payments.ErrInvalid) {
			log.Warn("RTDN purchase not found at Google", "err", err)
		} else {
			return err
		}
	}
	if err := s.markEvent(r.Context(), "google", push.Message.MessageID); err != nil {
		return err
	}
	w.WriteHeader(http.StatusOK)
	return nil
}

func (s *Server) handleRTDN(ctx context.Context, n *payments.RTDN) error {
	now := s.Svc.Now()
	switch {
	case n.VoidedPurchaseNotification != nil:
		v := n.VoidedPurchaseNotification
		found, err := s.Svc.RefundByTransaction(ctx, "google", v.OrderID, now)
		if err == nil && !found {
			_, err = s.Svc.RefundByTransaction(ctx, "google", "token:"+v.PurchaseToken, now)
		}
		return err
	case n.SubscriptionNotification != nil:
		sn := n.SubscriptionNotification
		t, err := s.Google.Subscription(ctx, sn.PurchaseToken)
		if err != nil {
			return err
		}
		switch sn.NotificationType {
		case payments.GoogleSubRevoked:
			_, err := s.Svc.RefundByTransaction(ctx, "google", t.TransactionID, now)
			return err
		case payments.GoogleSubExpired:
			return s.Svc.ExpireChain(ctx, "google", sn.PurchaseToken)
		case payments.GoogleSubPurchased, payments.GoogleSubRenewed, payments.GoogleSubRecovered, payments.GoogleSubRestarted:
			return s.applyFromStore(ctx, t, sn.PurchaseToken)
		}
		return nil
	case n.OneTimeProductNotification != nil:
		on := n.OneTimeProductNotification
		t, err := s.Google.Product(ctx, on.SKU, on.PurchaseToken)
		if err != nil {
			return err
		}
		if t.Revoked {
			_, err = s.Svc.RefundByTransaction(ctx, "google", t.TransactionID, now)
		}
		// New one-time purchases are recorded when the client calls
		// /v1/purchases/google (only the client knows which wallpaper).
		return err
	}
	return nil
}

func (s *Server) earnings(w http.ResponseWriter, r *http.Request) error {
	v := viewerFrom(r)
	pending, paid, err := s.Svc.Balances(r.Context(), v.ID)
	if err != nil {
		return err
	}
	var q core.Query
	limit := pageLimit(r)
	cond, err := keyset(r, &q, "created_at", "id", true)
	if err != nil {
		return err
	}
	rows, err := s.DB.Query(r.Context(), `SELECT id, source, wallpaper_id, period, gross_cents, store_fee_cents,
		platform_fee_cents, creator_cents, status, created_at FROM ledger_entries WHERE creator_id = `+q.Arg(v.ID)+
		cond+orderBy("created_at", "id", true)+" LIMIT "+strconv.Itoa(limit+1), q.Args()...)
	if err != nil {
		return err
	}
	items, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (core.LedgerEntry, error) {
		var e core.LedgerEntry
		return e, row.Scan(&e.ID, &e.Source, &e.WallpaperID, &e.Period, &e.GrossCents, &e.StoreFeeCents,
			&e.PlatformFeeCents, &e.CreatorCents, &e.Status, &e.CreatedAt)
	})
	if err != nil {
		return err
	}
	page := Page[core.LedgerEntry]{Items: items}
	if len(items) > limit {
		last := items[limit-1]
		page.Items = items[:limit]
		page.NextCursor = encodeCursor(keysetCursor{T: last.CreatedAt, ID: last.ID})
	}
	return ok(w, map[string]any{"currency": s.Cfg.Catalog.Currency, "pending_cents": pending, "paid_cents": paid, "entries": page})
}
