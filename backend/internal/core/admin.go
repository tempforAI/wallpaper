package core

import (
	"context"
	"regexp"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/jackc/pgx/v5"

	"github.com/tempforAI/wallpaper/backend/internal/db"
	"github.com/tempforAI/wallpaper/backend/internal/httpx"
)

// Moderate changes a wallpaper's review status. action is approve, reject
// or remove; reject and remove require a reason.
func (s *Service) Moderate(ctx context.Context, id, action, reason string) error {
	reason = strings.TrimSpace(reason)
	if utf8.RuneCountInString(reason) > 500 {
		return httpx.BadRequest("reason is too long (max 500 characters)")
	}
	var sql string
	switch action {
	case "approve":
		sql = `UPDATE wallpapers SET status = 'approved', reject_reason = NULL,
			approved_at = COALESCE(approved_at, now()), updated_at = now()
			WHERE id = $1 AND deleted_at IS NULL`
	case "reject", "remove":
		if reason == "" {
			return httpx.BadRequest("reason is required")
		}
		status := map[string]string{"reject": "rejected", "remove": "removed"}[action]
		sql = `UPDATE wallpapers SET status = '` + status + `', reject_reason = $2, updated_at = now()
			WHERE id = $1 AND deleted_at IS NULL`
	default:
		return httpx.BadRequest("unknown action")
	}
	args := []any{id}
	if action != "approve" {
		args = append(args, reason)
	}
	tag, err := s.DB.Exec(ctx, sql, args...)
	if err != nil {
		return err
	}
	if tag.RowsAffected() == 0 {
		return httpx.NotFound("wallpaper")
	}
	return nil
}

var slugPattern = regexp.MustCompile(`^[a-z0-9][a-z0-9-]{0,47}$`)

// CategoryInput is the payload for category create/update.
type CategoryInput struct {
	Slug     *string `json:"slug"`
	Name     *string `json:"name"`
	Sort     *int    `json:"sort"`
	CoverURL *string `json:"cover_url"`
}

func (in *CategoryInput) validate(create bool) error {
	if create && (in.Slug == nil || in.Name == nil) {
		return httpx.BadRequest("slug and name are required")
	}
	if in.Slug != nil && !slugPattern.MatchString(*in.Slug) {
		return httpx.BadRequest("slug must be lowercase letters, digits and dashes")
	}
	if in.Name != nil {
		n := strings.TrimSpace(*in.Name)
		if n == "" || utf8.RuneCountInString(n) > 50 {
			return httpx.BadRequest("name must be 1-50 characters")
		}
		in.Name = &n
	}
	if in.CoverURL != nil && *in.CoverURL != "" && !strings.HasPrefix(*in.CoverURL, "https://") && !strings.HasPrefix(*in.CoverURL, "http://") {
		return httpx.BadRequest("cover_url must be an http(s) URL")
	}
	return nil
}

// CategoryRow is a category with its sort key.
type CategoryRow struct {
	Category
	Sort int `json:"sort"`
}

// ListCategories returns all categories in display order.
func (s *Service) ListCategories(ctx context.Context) ([]CategoryRow, error) {
	rows, err := s.DB.Query(ctx, `SELECT id, slug, name, cover_url, sort FROM categories ORDER BY sort, name`)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(r pgx.CollectableRow) (CategoryRow, error) {
		var c CategoryRow
		return c, r.Scan(&c.ID, &c.Slug, &c.Name, &c.CoverURL, &c.Sort)
	})
}

// CreateCategory inserts a category.
func (s *Service) CreateCategory(ctx context.Context, in CategoryInput) (*CategoryRow, error) {
	if err := in.validate(true); err != nil {
		return nil, err
	}
	sort := 0
	if in.Sort != nil {
		sort = *in.Sort
	}
	var c CategoryRow
	err := s.DB.QueryRow(ctx, `INSERT INTO categories (slug, name, sort, cover_url) VALUES ($1, $2, $3, NULLIF($4, ''))
		RETURNING id, slug, name, cover_url, sort`, *in.Slug, *in.Name, sort, deref(in.CoverURL)).
		Scan(&c.ID, &c.Slug, &c.Name, &c.CoverURL, &c.Sort)
	if db.IsUniqueViolation(err) {
		return nil, httpx.Conflict("a category with this slug already exists")
	}
	return &c, err
}

// UpdateCategory patches a category.
func (s *Service) UpdateCategory(ctx context.Context, id string, in CategoryInput) (*CategoryRow, error) {
	if err := in.validate(false); err != nil {
		return nil, err
	}
	var c CategoryRow
	err := s.DB.QueryRow(ctx, `UPDATE categories SET
		slug = COALESCE($2, slug), name = COALESCE($3, name), sort = COALESCE($4, sort),
		cover_url = CASE WHEN $5::text IS NULL THEN cover_url ELSE NULLIF($5, '') END
		WHERE id = $1 RETURNING id, slug, name, cover_url, sort`, id, in.Slug, in.Name, in.Sort, in.CoverURL).
		Scan(&c.ID, &c.Slug, &c.Name, &c.CoverURL, &c.Sort)
	if IsNoRows(err) {
		return nil, httpx.NotFound("category")
	}
	if db.IsUniqueViolation(err) {
		return nil, httpx.Conflict("a category with this slug already exists")
	}
	return &c, err
}

// DeleteCategory deletes a category (its wallpapers become uncategorized).
func (s *Service) DeleteCategory(ctx context.Context, id string) error {
	tag, err := s.DB.Exec(ctx, `DELETE FROM categories WHERE id = $1`, id)
	if err != nil {
		return err
	}
	if tag.RowsAffected() == 0 {
		return httpx.NotFound("category")
	}
	return nil
}

func deref(p *string) string {
	if p == nil {
		return ""
	}
	return *p
}

// SetBanned bans or unbans a user. Banning revokes all sessions.
func (s *Service) SetBanned(ctx context.Context, userID string, banned bool, reason string) error {
	return s.InTx(ctx, func(tx pgx.Tx) error {
		var role string
		err := tx.QueryRow(ctx, `SELECT role FROM users WHERE id = $1 FOR UPDATE`, userID).Scan(&role)
		if IsNoRows(err) {
			return httpx.NotFound("user")
		}
		if err != nil {
			return err
		}
		if banned && role == "admin" {
			return httpx.Forbidden("admins cannot be banned; remove the admin role first")
		}
		if !banned {
			_, err = tx.Exec(ctx, `UPDATE users SET banned_at = NULL, ban_reason = NULL, updated_at = now() WHERE id = $1`, userID)
			return err
		}
		if _, err := tx.Exec(ctx, `UPDATE users SET banned_at = now(), ban_reason = NULLIF($2, ''), updated_at = now()
			WHERE id = $1`, userID, strings.TrimSpace(reason)); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `UPDATE refresh_tokens SET revoked_at = now() WHERE user_id = $1 AND revoked_at IS NULL`, userID); err != nil {
			return err
		}
		_, err = tx.Exec(ctx, `DELETE FROM admin_sessions WHERE user_id = $1`, userID)
		return err
	})
}

// Report is a user report.
type Report struct {
	ID         string     `json:"id"`
	ReporterID *string    `json:"reporter_id"`
	TargetType string     `json:"target_type"`
	TargetID   string     `json:"target_id"`
	Reason     string     `json:"reason"`
	Status     string     `json:"status"`
	ResolvedAt *time.Time `json:"resolved_at"`
	CreatedAt  time.Time  `json:"created_at"`
}

// ReportColumns matches ScanReport.
const ReportColumns = `id, reporter_id, target_type, target_id, reason, status, resolved_at, created_at`

// ScanReport scans a report row.
func ScanReport(r scanner) (Report, error) {
	var rep Report
	err := r.Scan(&rep.ID, &rep.ReporterID, &rep.TargetType, &rep.TargetID, &rep.Reason, &rep.Status, &rep.ResolvedAt, &rep.CreatedAt)
	return rep, err
}

// ResolveReport closes a report.
func (s *Service) ResolveReport(ctx context.Context, id, adminID string) error {
	tag, err := s.DB.Exec(ctx, `UPDATE reports SET status = 'resolved', resolved_by = $2, resolved_at = now()
		WHERE id = $1`, id, nullUUID(adminID))
	if err != nil {
		return err
	}
	if tag.RowsAffected() == 0 {
		return httpx.NotFound("report")
	}
	return nil
}

// Dashboard holds the admin overview counts.
type Dashboard struct {
	Users             int64 `json:"users"`
	NewUsers7d        int64 `json:"new_users_7d"`
	Members           int64 `json:"members"`
	Wallpapers        int64 `json:"wallpapers"`
	PendingWallpapers int64 `json:"pending_wallpapers"`
	OpenReports       int64 `json:"open_reports"`
	Downloads7d       int64 `json:"downloads_7d"`
	Revenue30dCents   int64 `json:"revenue_30d_cents"`
	PendingPayouts    int64 `json:"pending_payout_cents"`
}

// LoadDashboard computes the overview counts.
func (s *Service) LoadDashboard(ctx context.Context) (Dashboard, error) {
	var d Dashboard
	err := s.DB.QueryRow(ctx, `SELECT
		(SELECT count(*) FROM users),
		(SELECT count(*) FROM users WHERE created_at > now() - interval '7 days'),
		(SELECT count(*) FROM users WHERE membership_expires_at > now()),
		(SELECT count(*) FROM wallpapers WHERE status = 'approved'),
		(SELECT count(*) FROM wallpapers WHERE status = 'pending'),
		(SELECT count(*) FROM reports WHERE status = 'open'),
		(SELECT count(*) FROM downloads WHERE created_at > now() - interval '7 days'),
		(SELECT COALESCE(sum(amount_cents), 0) FROM purchases WHERE status <> 'refunded' AND purchased_at > now() - interval '30 days'),
		(SELECT COALESCE(sum(creator_cents), 0) FROM ledger_entries WHERE status = 'pending')`).
		Scan(&d.Users, &d.NewUsers7d, &d.Members, &d.Wallpapers, &d.PendingWallpapers, &d.OpenReports,
			&d.Downloads7d, &d.Revenue30dCents, &d.PendingPayouts)
	return d, err
}
