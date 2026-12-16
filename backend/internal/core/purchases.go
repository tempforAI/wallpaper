package core

import (
	"context"
	"fmt"
	"net/http"
	"time"

	"github.com/jackc/pgx/v5"

	"github.com/tempforAI/wallpaper/backend/internal/config"
	"github.com/tempforAI/wallpaper/backend/internal/db"
	"github.com/tempforAI/wallpaper/backend/internal/httpx"
	"github.com/tempforAI/wallpaper/backend/internal/payments"
)

// Purchase is the public purchase object.
type Purchase struct {
	ID          string     `json:"id"`
	Store       string     `json:"store"`
	ProductID   string     `json:"product_id"`
	WallpaperID *string    `json:"wallpaper_id"`
	Kind        string     `json:"kind"`
	AmountCents int64      `json:"amount_cents"`
	Currency    string     `json:"currency"`
	Status      string     `json:"status"`
	PurchasedAt time.Time  `json:"purchased_at"`
	ExpiresAt   *time.Time `json:"expires_at"`
}

// PurchaseColumns matches ScanPurchase.
const PurchaseColumns = `id, store, product_id, wallpaper_id, kind, amount_cents, currency, status, purchased_at, expires_at`

// ScanPurchase scans a purchase row; an active membership whose expiry has
// passed is reported as expired.
func (s *Service) ScanPurchase(row scanner) (Purchase, error) {
	var p Purchase
	err := row.Scan(&p.ID, &p.Store, &p.ProductID, &p.WallpaperID, &p.Kind, &p.AmountCents, &p.Currency,
		&p.Status, &p.PurchasedAt, &p.ExpiresAt)
	if err == nil && p.Status == "active" && p.ExpiresAt != nil && !p.ExpiresAt.After(s.Now()) {
		p.Status = "expired"
	}
	return p, err
}

// errPending is returned when a store purchase is not completed yet.
var errPending = httpx.Errorf(http.StatusPaymentRequired, "payment_required", "the purchase is not completed yet")

// ApplyTransaction records a verified store transaction for userID and
// grants what it buys. It is idempotent per (store, transaction id).
// wallpaperID is required for tier products.
func (s *Service) ApplyTransaction(ctx context.Context, userID string, t *payments.Transaction, wallpaperID *string) (*Purchase, error) {
	product, ok := s.Cfg.Catalog.Lookup(t.ProductID)
	if !ok {
		return nil, httpx.BadRequest("unknown product %q", t.ProductID)
	}
	if t.Pending {
		return nil, errPending
	}
	if t.AccountToken != "" && t.AccountToken != userID {
		return nil, httpx.Forbidden("this purchase belongs to another account")
	}
	if product.Tier != nil && (wallpaperID == nil || *wallpaperID == "") {
		// Renewals/notifications for an already recorded tier purchase come
		// without a wallpaper id; use the recorded one.
		var existing *string
		err := s.DB.QueryRow(ctx, `SELECT wallpaper_id FROM purchases WHERE store = $1 AND transaction_id = $2`,
			t.Store, t.TransactionID).Scan(&existing)
		if err != nil || existing == nil {
			return nil, httpx.BadRequest("wallpaper_id is required for this product")
		}
		wallpaperID = existing
	}
	if product.Membership != nil {
		wallpaperID = nil
	}

	var out Purchase
	err := s.InTx(ctx, func(tx pgx.Tx) error {
		// Lock the buyer so concurrent purchases serialize membership math.
		u, err := ScanUser(tx.QueryRow(ctx, `SELECT `+UserColumns+` FROM users WHERE id = $1 FOR UPDATE`, userID))
		if IsNoRows(err) {
			return httpx.NotFound("user")
		}
		if err != nil {
			return err
		}

		var ownerID *string
		existing, err := s.ScanPurchase(tx.QueryRow(ctx, `SELECT `+PurchaseColumns+`
			FROM purchases WHERE store = $1 AND transaction_id = $2 FOR UPDATE`, t.Store, t.TransactionID))
		if err == nil {
			if err := tx.QueryRow(ctx, `SELECT user_id FROM purchases WHERE id = $1`, existing.ID).Scan(&ownerID); err != nil {
				return err
			}
			if ownerID == nil || *ownerID != userID {
				return httpx.Conflict("this transaction was already used by another account")
			}
			out = existing
			if t.Revoked && existing.Status != "refunded" {
				return s.refundLocked(ctx, tx, existing.ID, timeOr(t.RevokedAt, s.Now()))
			}
			return nil
		}
		if !IsNoRows(err) {
			return err
		}

		kind, amount := "membership", int64(0)
		var creatorID *string
		var expires *time.Time
		if product.Tier != nil {
			kind, amount = "wallpaper", product.Tier.AmountCents
			var access, status string
			var tier *string
			var deleted *time.Time
			err := tx.QueryRow(ctx, `SELECT creator_id, access, price_tier, status, deleted_at FROM wallpapers WHERE id = $1`,
				*wallpaperID).Scan(&creatorID, &access, &tier, &status, &deleted)
			if IsNoRows(err) {
				return httpx.NotFound("wallpaper")
			}
			if err != nil {
				return err
			}
			if access != "paid" || tier == nil || *tier != product.Tier.ID {
				return httpx.BadRequest("product %s does not match the price of this wallpaper", t.ProductID)
			}
			if status != "approved" || deleted != nil {
				return httpx.BadRequest("this wallpaper is not on sale")
			}
		} else {
			amount = product.Membership.AmountCents
			expires = t.ExpiresAt
			if expires == nil { // mock store: extend from the current expiry
				start := s.Now()
				if u.MemberActive(start) {
					start = *u.MembershipExpiresAt
				}
				e, err := config.AddPeriod(start, product.Membership.Period)
				if err != nil {
					return err
				}
				expires = &e
			}
		}

		status := "active"
		if t.Revoked {
			status = "refunded"
		}
		purchasedAt := t.PurchasedAt
		if purchasedAt.IsZero() {
			purchasedAt = s.Now()
		}
		out, err = s.ScanPurchase(tx.QueryRow(ctx, `INSERT INTO purchases
			(user_id, store, product_id, kind, wallpaper_id, transaction_id, original_transaction_id, purchase_token,
			 amount_cents, currency, status, environment, purchased_at, expires_at, refunded_at)
			VALUES ($1, $2, $3, $4, $5, $6, NULLIF($7, ''), NULLIF($8, ''), $9, $10, $11, NULLIF($12, ''), $13, $14, $15)
			RETURNING `+PurchaseColumns,
			userID, t.Store, t.ProductID, kind, wallpaperID, t.TransactionID, t.OriginalTransactionID, t.PurchaseToken,
			amount, s.Cfg.Catalog.Currency, status, t.Environment, purchasedAt, expires, t.RevokedAt))
		if err != nil {
			return err
		}
		if t.Revoked {
			return nil
		}
		if kind == "membership" {
			_, err = tx.Exec(ctx, `UPDATE users SET
				membership_product_id = CASE WHEN membership_expires_at IS NULL OR membership_expires_at <= $2
					THEN $3 ELSE membership_product_id END,
				membership_expires_at = GREATEST(COALESCE(membership_expires_at, $2), $2),
				updated_at = now()
				WHERE id = $1`, userID, *expires, t.ProductID)
			return err
		}
		if creatorID == nil {
			return nil
		}
		storeFee, platformFee, creator := SplitSale(amount, s.Cfg.StoreFeePercent, s.Cfg.PlatformFeePercent)
		_, err = tx.Exec(ctx, `INSERT INTO ledger_entries
			(creator_id, source, wallpaper_id, purchase_id, gross_cents, store_fee_cents, platform_fee_cents, creator_cents, currency)
			VALUES ($1, 'sale', $2, $3, $4, $5, $6, $7, $8)`,
			*creatorID, *wallpaperID, out.ID, amount, storeFee, platformFee, creator, s.Cfg.Catalog.Currency)
		return err
	})
	if db.IsUniqueViolation(err) {
		return nil, httpx.Conflict("this transaction was already recorded")
	}
	if err != nil {
		return nil, err
	}
	return &out, nil
}

func timeOr(t *time.Time, def time.Time) time.Time {
	if t != nil {
		return *t
	}
	return def
}

// RefundByTransaction marks the purchase refunded, reverses its ledger entry
// and recomputes membership. Unknown transactions are ignored (false).
func (s *Service) RefundByTransaction(ctx context.Context, store, transactionID string, at time.Time) (bool, error) {
	found := false
	err := s.InTx(ctx, func(tx pgx.Tx) error {
		var id, status string
		err := tx.QueryRow(ctx, `SELECT id, status FROM purchases WHERE store = $1 AND transaction_id = $2 FOR UPDATE`,
			store, transactionID).Scan(&id, &status)
		if IsNoRows(err) {
			return nil
		}
		if err != nil {
			return err
		}
		found = true
		if status == "refunded" {
			return nil
		}
		return s.refundLocked(ctx, tx, id, at)
	})
	return found, err
}

// refundLocked refunds a purchase whose row is locked by tx.
func (s *Service) refundLocked(ctx context.Context, tx pgx.Tx, purchaseID string, at time.Time) error {
	var userID *string
	var kind string
	err := tx.QueryRow(ctx, `UPDATE purchases SET status = 'refunded', refunded_at = $2 WHERE id = $1
		RETURNING user_id, kind`, purchaseID, at).Scan(&userID, &kind)
	if err != nil {
		return err
	}
	// Reverse the sale (a negative entry keeps the audit trail and claws
	// back an already paid share from the next payout).
	if _, err := tx.Exec(ctx, `INSERT INTO ledger_entries
		(creator_id, source, wallpaper_id, purchase_id, gross_cents, store_fee_cents, platform_fee_cents, creator_cents, currency)
		SELECT creator_id, 'refund', wallpaper_id, purchase_id, -gross_cents, -store_fee_cents, -platform_fee_cents,
			-creator_cents, currency
		FROM ledger_entries WHERE purchase_id = $1 AND source = 'sale'
		ON CONFLICT DO NOTHING`, purchaseID); err != nil {
		return err
	}
	if kind == "membership" && userID != nil {
		return RecomputeMembership(ctx, tx, *userID)
	}
	return nil
}

// RecomputeMembership sets the user's membership expiry from their
// non-refunded membership purchases.
func RecomputeMembership(ctx context.Context, q db.Querier, userID string) error {
	_, err := q.Exec(ctx, `UPDATE users u SET
		membership_expires_at = m.expires_at,
		membership_product_id = m.product_id,
		updated_at = now()
		FROM (SELECT
			(SELECT max(expires_at) FROM purchases WHERE user_id = $1 AND kind = 'membership' AND status <> 'refunded') AS expires_at,
			(SELECT product_id FROM purchases WHERE user_id = $1 AND kind = 'membership' AND status <> 'refunded'
				ORDER BY expires_at DESC NULLS LAST LIMIT 1) AS product_id) m
		WHERE u.id = $1`, userID)
	return err
}

// ExpireChain marks the purchases of a subscription chain as expired.
func (s *Service) ExpireChain(ctx context.Context, store, originalTransactionID string) error {
	_, err := s.DB.Exec(ctx, `UPDATE purchases SET status = 'expired'
		WHERE store = $1 AND original_transaction_id = $2 AND status = 'active' AND expires_at <= now()`,
		store, originalTransactionID)
	return err
}

// UserForChain finds the user of an earlier purchase in the same
// subscription chain or with the same purchase token.
func (s *Service) UserForChain(ctx context.Context, store, originalTransactionID string) (string, error) {
	var userID *string
	err := s.DB.QueryRow(ctx, `SELECT user_id FROM purchases
		WHERE store = $1 AND (original_transaction_id = $2 OR purchase_token = $2) AND user_id IS NOT NULL
		ORDER BY purchased_at DESC LIMIT 1`, store, originalTransactionID).Scan(&userID)
	if IsNoRows(err) || userID == nil {
		return "", nil
	}
	return *userID, err
}

// MockTransaction builds a transaction for the development mock store.
func (s *Service) MockTransaction(productID string) *payments.Transaction {
	return &payments.Transaction{
		Store:         "mock",
		TransactionID: fmt.Sprintf("mock-%d-%s", s.Now().UnixNano(), randomSuffix()),
		ProductID:     productID,
		PurchasedAt:   s.Now(),
		Environment:   "Mock",
	}
}
