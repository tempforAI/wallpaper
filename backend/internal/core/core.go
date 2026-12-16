// Package core holds the domain logic shared by the JSON API and the admin
// console: view assembly, entitlements, purchases and the creator ledger,
// moderation and account lifecycle.
package core

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"log/slog"
	"strconv"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/tempforAI/wallpaper/backend/internal/config"
	"github.com/tempforAI/wallpaper/backend/internal/storage"
)

// Service bundles the dependencies of the domain logic.
type Service struct {
	DB    *pgxpool.Pool
	Store storage.Store
	Cfg   *config.Config
	Log   *slog.Logger
	Now   func() time.Time
}

// NewService creates a Service.
func NewService(db *pgxpool.Pool, store storage.Store, cfg *config.Config, log *slog.Logger) *Service {
	return &Service{DB: db, Store: store, Cfg: cfg, Log: log, Now: func() time.Time { return time.Now().UTC() }}
}

// Viewer is the authenticated caller (nil for anonymous requests).
type Viewer struct {
	ID     string
	Admin  bool
	Member bool
}

// IDOrNil returns the viewer id for SQL parameters (NULL when anonymous).
func (v *Viewer) IDOrNil() any {
	if v == nil {
		return nil
	}
	return v.ID
}

// Query accumulates positional arguments while building SQL.
type Query struct{ args []any }

// Arg appends v and returns its placeholder ($n).
func (q *Query) Arg(v any) string {
	q.args = append(q.args, v)
	return "$" + strconv.Itoa(len(q.args))
}

// Args returns the accumulated arguments.
func (q *Query) Args() []any { return q.args }

// InTx runs fn in a transaction.
func (s *Service) InTx(ctx context.Context, fn func(pgx.Tx) error) error {
	return pgx.BeginFunc(ctx, s.DB, fn)
}

// IsNoRows reports whether err is pgx.ErrNoRows.
func IsNoRows(err error) bool { return errors.Is(err, pgx.ErrNoRows) }

func (s *Service) displayURL(ctx context.Context, key *string) *string {
	if key == nil || *key == "" {
		return nil
	}
	u, err := s.Store.DisplayURL(ctx, *key)
	if err != nil {
		s.Log.Warn("display url", "key", *key, "err", err)
		return nil
	}
	return &u
}

// percentOf returns amount*pct/100 rounded half up (for non-negative inputs).
func percentOf(amount int64, pct int) int64 {
	return (amount*int64(pct) + 50) / 100
}

// SplitSale splits a gross amount into store fee, platform fee and creator
// share: the store fee is taken from the gross, the platform fee from what
// remains, the creator gets the rest.
func SplitSale(gross int64, storePct, platformPct int) (storeFee, platformFee, creator int64) {
	storeFee = percentOf(gross, storePct)
	net := gross - storeFee
	platformFee = percentOf(net, platformPct)
	return storeFee, platformFee, net - platformFee
}

func randomSuffix() string {
	b := make([]byte, 6)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}
