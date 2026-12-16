package core

import (
	"context"
	"sort"
	"time"

	"github.com/jackc/pgx/v5"

	"github.com/tempforAI/wallpaper/backend/internal/httpx"
)

// Settlement is the result of a membership pool settlement.
type Settlement struct {
	Month            string       `json:"month"`
	GrossCents       int64        `json:"gross_cents"`
	StoreFeeCents    int64        `json:"store_fee_cents"`
	PlatformFeeCents int64        `json:"platform_fee_cents"`
	PoolCents        int64        `json:"pool_cents"`
	MemberDownloads  int64        `json:"member_downloads"`
	Currency         string       `json:"currency"`
	Shares           []CreatorCut `json:"shares"`
	AlreadySettled   bool         `json:"already_settled"`
	CreatedAt        time.Time    `json:"created_at"`
}

// CreatorCut is one creator's share of a pool.
type CreatorCut struct {
	CreatorID    string `json:"creator_id"`
	Downloads    int64  `json:"downloads"`
	CreatorCents int64  `json:"creator_cents"`
}

// ParseMonth parses "YYYY-MM" and returns the [start, end) range in UTC.
func ParseMonth(month string) (time.Time, time.Time, error) {
	start, err := time.Parse("2006-01", month)
	if err != nil || len(month) != 7 {
		return time.Time{}, time.Time{}, httpx.BadRequest("month must be formatted as YYYY-MM")
	}
	return start, start.AddDate(0, 1, 0), nil
}

// SplitProportional splits total among weights using the largest remainder
// method, so the parts always add up to total exactly.
func SplitProportional(total int64, weights []int64) []int64 {
	out := make([]int64, len(weights))
	var sum int64
	for _, w := range weights {
		sum += w
	}
	if sum == 0 || total <= 0 {
		return out
	}
	type rem struct {
		i int
		r int64
	}
	rems := make([]rem, len(weights))
	var given int64
	for i, w := range weights {
		out[i] = total * w / sum
		given += out[i]
		rems[i] = rem{i, total * w % sum}
	}
	sort.SliceStable(rems, func(a, b int) bool { return rems[a].r > rems[b].r })
	for k := 0; given < total; k++ {
		out[rems[k%len(rems)].i]++
		given++
	}
	return out
}

// SettleMembershipPool splits a finished month's net membership revenue
// (after store and platform fees) among creators of membership wallpapers,
// proportionally to distinct member downloads (member, wallpaper) that month.
// Settling the same month again returns the stored result.
func (s *Service) SettleMembershipPool(ctx context.Context, month, adminID string) (*Settlement, error) {
	start, end, err := ParseMonth(month)
	if err != nil {
		return nil, err
	}
	if end.After(s.Now()) {
		return nil, httpx.BadRequest("month %s has not ended yet", month)
	}
	res := &Settlement{Month: month, Currency: s.Cfg.Catalog.Currency, Shares: []CreatorCut{}}
	err = s.InTx(ctx, func(tx pgx.Tx) error {
		// Serialize settlements of the same month.
		if _, err := tx.Exec(ctx, `SELECT pg_advisory_xact_lock(hashtext('pool:' || $1))`, month); err != nil {
			return err
		}
		err := tx.QueryRow(ctx, `SELECT gross_cents, store_fee_cents, platform_fee_cents, pool_cents, member_downloads,
			currency, created_at FROM membership_pool_settlements WHERE month = $1`, month).
			Scan(&res.GrossCents, &res.StoreFeeCents, &res.PlatformFeeCents, &res.PoolCents, &res.MemberDownloads,
				&res.Currency, &res.CreatedAt)
		if err == nil {
			res.AlreadySettled = true
			rows, err := tx.Query(ctx, `SELECT creator_id, creator_cents FROM ledger_entries
				WHERE source = 'membership_pool' AND period = $1 AND creator_id IS NOT NULL ORDER BY creator_cents DESC`, month)
			if err != nil {
				return err
			}
			res.Shares, err = pgx.CollectRows(rows, func(r pgx.CollectableRow) (CreatorCut, error) {
				var c CreatorCut
				return c, r.Scan(&c.CreatorID, &c.CreatorCents)
			})
			return err
		}
		if !IsNoRows(err) {
			return err
		}

		if err := tx.QueryRow(ctx, `SELECT COALESCE(sum(amount_cents), 0) FROM purchases
			WHERE kind = 'membership' AND status <> 'refunded' AND purchased_at >= $1 AND purchased_at < $2`,
			start, end).Scan(&res.GrossCents); err != nil {
			return err
		}
		res.StoreFeeCents, res.PlatformFeeCents, res.PoolCents =
			SplitSale(res.GrossCents, s.Cfg.StoreFeePercent, s.Cfg.PlatformFeePercent)

		rows, err := tx.Query(ctx, `SELECT w.creator_id, count(DISTINCT (d.user_id, d.wallpaper_id))
			FROM downloads d JOIN wallpapers w ON w.id = d.wallpaper_id
			WHERE d.member_download AND d.created_at >= $1 AND d.created_at < $2
			GROUP BY w.creator_id ORDER BY w.creator_id`, start, end)
		if err != nil {
			return err
		}
		cuts, err := pgx.CollectRows(rows, func(r pgx.CollectableRow) (CreatorCut, error) {
			var c CreatorCut
			return c, r.Scan(&c.CreatorID, &c.Downloads)
		})
		if err != nil {
			return err
		}
		weights := make([]int64, len(cuts))
		for i, c := range cuts {
			weights[i] = c.Downloads
			res.MemberDownloads += c.Downloads
		}
		// No member downloads: nothing is distributed, the pool stays with the platform.
		creatorParts := SplitProportional(res.PoolCents, weights)
		grossParts := SplitProportional(res.GrossCents, weights)
		storeParts := SplitProportional(res.StoreFeeCents, weights)
		platformParts := SplitProportional(res.PlatformFeeCents, weights)
		for i := range cuts {
			cuts[i].CreatorCents = creatorParts[i]
			if _, err := tx.Exec(ctx, `INSERT INTO ledger_entries
				(creator_id, source, period, gross_cents, store_fee_cents, platform_fee_cents, creator_cents, currency)
				VALUES ($1, 'membership_pool', $2, $3, $4, $5, $6, $7)`,
				cuts[i].CreatorID, month, grossParts[i], storeParts[i], platformParts[i], creatorParts[i], res.Currency); err != nil {
				return err
			}
		}
		res.Shares = cuts
		return tx.QueryRow(ctx, `INSERT INTO membership_pool_settlements
			(month, gross_cents, store_fee_cents, platform_fee_cents, pool_cents, member_downloads, currency, created_by)
			VALUES ($1, $2, $3, $4, $5, $6, $7, $8) RETURNING created_at`,
			month, res.GrossCents, res.StoreFeeCents, res.PlatformFeeCents, res.PoolCents, res.MemberDownloads,
			res.Currency, nullUUID(adminID)).Scan(&res.CreatedAt)
	})
	if err != nil {
		return nil, err
	}
	return res, nil
}

func nullUUID(id string) any {
	if id == "" {
		return nil
	}
	return id
}

// Payout records a payment to a creator.
type Payout struct {
	ID          string    `json:"id"`
	CreatorID   string    `json:"creator_id"`
	AmountCents int64     `json:"amount_cents"`
	Currency    string    `json:"currency"`
	Entries     int64     `json:"entries"`
	CreatedAt   time.Time `json:"created_at"`
}

// MarkPaid marks all pending ledger entries of a creator as paid in one
// payout. Fails with conflict when the pending balance is not positive.
func (s *Service) MarkPaid(ctx context.Context, creatorID, adminID string) (*Payout, error) {
	p := &Payout{CreatorID: creatorID, Currency: s.Cfg.Catalog.Currency}
	err := s.InTx(ctx, func(tx pgx.Tx) error {
		rows, err := tx.Query(ctx, `SELECT id, creator_cents FROM ledger_entries
			WHERE creator_id = $1 AND status = 'pending' FOR UPDATE`, creatorID)
		if err != nil {
			return err
		}
		// Only the entries locked here are summed and marked paid: entries
		// inserted concurrently stay pending for the next payout.
		var ids []string
		for rows.Next() {
			var id string
			var cents int64
			if err := rows.Scan(&id, &cents); err != nil {
				rows.Close()
				return err
			}
			ids = append(ids, id)
			p.AmountCents += cents
		}
		rows.Close()
		if err := rows.Err(); err != nil {
			return err
		}
		p.Entries = int64(len(ids))
		if p.AmountCents <= 0 {
			return httpx.Conflict("nothing to pay: the pending balance is not positive")
		}
		if err := tx.QueryRow(ctx, `INSERT INTO payouts (creator_id, amount_cents, currency, created_by)
			VALUES ($1, $2, $3, $4) RETURNING id, created_at`,
			creatorID, p.AmountCents, p.Currency, nullUUID(adminID)).Scan(&p.ID, &p.CreatedAt); err != nil {
			return err
		}
		_, err = tx.Exec(ctx, `UPDATE ledger_entries SET status = 'paid', payout_id = $2, paid_at = now()
			WHERE id = ANY($1::uuid[]) AND status = 'pending'`, ids, p.ID)
		return err
	})
	if err != nil {
		return nil, err
	}
	return p, nil
}

// LedgerEntry is the public ledger entry.
type LedgerEntry struct {
	ID               string    `json:"id"`
	Source           string    `json:"source"`
	WallpaperID      *string   `json:"wallpaper_id"`
	Period           *string   `json:"period"`
	GrossCents       int64     `json:"gross_cents"`
	StoreFeeCents    int64     `json:"store_fee_cents"`
	PlatformFeeCents int64     `json:"platform_fee_cents"`
	CreatorCents     int64     `json:"creator_cents"`
	Status           string    `json:"status"`
	CreatedAt        time.Time `json:"created_at"`
}

// Balances returns the pending and paid totals of a creator.
func (s *Service) Balances(ctx context.Context, creatorID string) (pending, paid int64, err error) {
	err = s.DB.QueryRow(ctx, `SELECT
		COALESCE(sum(creator_cents) FILTER (WHERE status = 'pending'), 0),
		COALESCE(sum(creator_cents) FILTER (WHERE status = 'paid'), 0)
		FROM ledger_entries WHERE creator_id = $1`, creatorID).Scan(&pending, &paid)
	return
}

// CreatorBalance is a row of the admin payouts overview.
type CreatorBalance struct {
	CreatorID    string `json:"creator_id"`
	DisplayName  string `json:"display_name"`
	PendingCents int64  `json:"pending_cents"`
	PaidCents    int64  `json:"paid_cents"`
}

// CreatorBalances lists creators with ledger entries, largest pending first.
func (s *Service) CreatorBalances(ctx context.Context, limit int) ([]CreatorBalance, error) {
	rows, err := s.DB.Query(ctx, `SELECT u.id, u.display_name,
		COALESCE(sum(l.creator_cents) FILTER (WHERE l.status = 'pending'), 0) AS pending,
		COALESCE(sum(l.creator_cents) FILTER (WHERE l.status = 'paid'), 0)
		FROM ledger_entries l JOIN users u ON u.id = l.creator_id
		GROUP BY u.id, u.display_name ORDER BY pending DESC, u.display_name LIMIT $1`, limit)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(r pgx.CollectableRow) (CreatorBalance, error) {
		var b CreatorBalance
		return b, r.Scan(&b.CreatorID, &b.DisplayName, &b.PendingCents, &b.PaidCents)
	})
}
