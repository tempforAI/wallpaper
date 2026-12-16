package core

import (
	"context"
	"time"

	"github.com/jackc/pgx/v5"

	"github.com/tempforAI/wallpaper/backend/internal/db"
	"github.com/tempforAI/wallpaper/backend/internal/httpx"
)

// Category is the public category object.
type Category struct {
	ID       string  `json:"id"`
	Slug     string  `json:"slug"`
	Name     string  `json:"name"`
	CoverURL *string `json:"cover_url"`
}

// Price is the price block of a paid wallpaper.
type Price struct {
	Tier            string `json:"tier"`
	AmountCents     int64  `json:"amount_cents"`
	Currency        string `json:"currency"`
	AppleProductID  string `json:"apple_product_id"`
	GoogleProductID string `json:"google_product_id"`
}

// WallpaperStats are the denormalized counters.
type WallpaperStats struct {
	Likes     int `json:"likes"`
	Favorites int `json:"favorites"`
	Comments  int `json:"comments"`
	Downloads int `json:"downloads"`
}

// WallpaperViewer holds viewer-specific flags.
type WallpaperViewer struct {
	Liked     bool `json:"liked"`
	Favorited bool `json:"favorited"`
	Owned     bool `json:"owned"`
	Entitled  bool `json:"entitled"`
}

// Wallpaper is the public wallpaper object.
type Wallpaper struct {
	ID              string          `json:"id"`
	Title           string          `json:"title"`
	Description     string          `json:"description"`
	Kind            string          `json:"kind"`
	Status          string          `json:"status"`
	RejectReason    *string         `json:"reject_reason"`
	Access          string          `json:"access"`
	Price           *Price          `json:"price"`
	Width           int             `json:"width"`
	Height          int             `json:"height"`
	DurationMS      *int            `json:"duration_ms"`
	ThumbnailURL    *string         `json:"thumbnail_url"`
	PreviewURL      *string         `json:"preview_url"`
	PreviewVideoURL *string         `json:"preview_video_url"`
	Category        *Category       `json:"category"`
	Tags            []string        `json:"tags"`
	Creator         UserSummary     `json:"creator"`
	Stats           WallpaperStats  `json:"stats"`
	Viewer          WallpaperViewer `json:"viewer"`
	CreatedAt       time.Time       `json:"created_at"`

	PriceTier *string   `json:"-"`
	SortKey   time.Time `json:"-"` // value of the sortExpr given to WallpaperSelect
}

// WallpaperSelect returns the SELECT list and FROM clause used by every
// wallpaper listing. Tables are aliased w (wallpapers), u (creator) and c
// (category). sortExpr (a timestamptz expression, default w.created_at) is
// selected into SortKey for keyset paging; it may reference tables joined
// after the returned FROM clause. Append JOIN/WHERE/ORDER BY/LIMIT and scan
// with ScanWallpapers.
func WallpaperSelect(q *Query, viewer *Viewer, sortExpr string) string {
	if sortExpr == "" {
		sortExpr = "w.created_at"
	}
	v := q.Arg(viewer.IDOrNil()) + "::uuid"
	return `SELECT w.id, w.title, w.description, w.kind, w.status, w.reject_reason, w.access, w.price_tier,
		w.width, w.height, w.duration_ms, w.likes_count, w.favorites_count, w.comments_count, w.downloads_count,
		w.created_at, u.id, u.display_name, u.avatar_key, c.id, c.slug, c.name, c.cover_url,
		COALESCE((SELECT array_agg(t.tag ORDER BY t.tag) FROM wallpaper_tags t WHERE t.wallpaper_id = w.id), '{}'),
		COALESCE((SELECT jsonb_object_agg(a.role, a.key) FROM wallpaper_assets a WHERE a.wallpaper_id = w.id), '{}'),
		EXISTS (SELECT 1 FROM likes l WHERE l.wallpaper_id = w.id AND l.user_id = ` + v + `),
		EXISTS (SELECT 1 FROM favorites f WHERE f.wallpaper_id = w.id AND f.user_id = ` + v + `),
		EXISTS (SELECT 1 FROM purchases p WHERE p.wallpaper_id = w.id AND p.user_id = ` + v + `
			AND p.kind = 'wallpaper' AND p.status = 'active'),
		` + sortExpr + `
	FROM wallpapers w
	JOIN users u ON u.id = w.creator_id
	LEFT JOIN categories c ON c.id = w.category_id`
}

// ScanWallpapers reads all rows selected with WallpaperSelect.
func (s *Service) ScanWallpapers(ctx context.Context, rows pgx.Rows, viewer *Viewer) ([]Wallpaper, error) {
	defer rows.Close()
	out := []Wallpaper{}
	for rows.Next() {
		var w Wallpaper
		var creatorAvatar *string
		var catID, catSlug, catName, catCover *string
		var assets map[string]string
		err := rows.Scan(&w.ID, &w.Title, &w.Description, &w.Kind, &w.Status, &w.RejectReason, &w.Access, &w.PriceTier,
			&w.Width, &w.Height, &w.DurationMS, &w.Stats.Likes, &w.Stats.Favorites, &w.Stats.Comments, &w.Stats.Downloads,
			&w.CreatedAt, &w.Creator.ID, &w.Creator.DisplayName, &creatorAvatar, &catID, &catSlug, &catName, &catCover,
			&w.Tags, &assets, &w.Viewer.Liked, &w.Viewer.Favorited, &w.Viewer.Owned, &w.SortKey)
		if err != nil {
			return nil, err
		}
		w.Creator.AvatarURL = s.displayURL(ctx, creatorAvatar)
		if catID != nil {
			w.Category = &Category{ID: *catID, Slug: *catSlug, Name: *catName, CoverURL: catCover}
		}
		if w.Access == "paid" && w.PriceTier != nil {
			if t, ok := s.Cfg.Catalog.Tier(*w.PriceTier); ok {
				w.Price = &Price{Tier: t.ID, AmountCents: t.AmountCents, Currency: t.Currency,
					AppleProductID: t.AppleProductID, GoogleProductID: t.GoogleProductID}
			}
		}
		w.Viewer.Entitled = Entitled(w.Access, w.Creator.ID, viewer, w.Viewer.Owned)
		s.fillDisplayURLs(ctx, &w, assets)
		out = append(out, w)
	}
	return out, rows.Err()
}

func (s *Service) fillDisplayURLs(ctx context.Context, w *Wallpaper, assets map[string]string) {
	key := func(roles ...string) *string {
		for _, r := range roles {
			if k, ok := assets[r]; ok {
				return &k
			}
		}
		return nil
	}
	w.ThumbnailURL = s.displayURL(ctx, key("thumbnail", "preview"))
	// Display images never expose the full original of a non-free item.
	if w.Access == "free" {
		w.PreviewURL = s.displayURL(ctx, key("preview", "original", "live_photo_image", "thumbnail"))
		w.PreviewVideoURL = s.displayURL(ctx, key("preview_video", "video", "live_photo_video"))
	} else {
		w.PreviewURL = s.displayURL(ctx, key("preview", "thumbnail"))
		w.PreviewVideoURL = s.displayURL(ctx, key("preview_video"))
	}
}

// Entitled reports whether viewer may download the full assets.
func Entitled(access, creatorID string, v *Viewer, owned bool) bool {
	if access == "free" {
		return true
	}
	if v == nil {
		return false
	}
	if v.Admin || v.ID == creatorID {
		return true
	}
	if access == "membership" {
		return v.Member
	}
	return owned
}

// CanSee reports whether viewer may see a wallpaper with the given status.
func CanSee(status, creatorID string, v *Viewer) bool {
	return status == "approved" || (v != nil && (v.Admin || v.ID == creatorID))
}

// GetWallpaper loads one wallpaper view. Non-approved items are visible only
// to their creator and admins; deleted items to admins and owners of a
// purchase.
func (s *Service) GetWallpaper(ctx context.Context, q db.Querier, id string, viewer *Viewer) (*Wallpaper, error) {
	var qb Query
	sql := WallpaperSelect(&qb, viewer, "") + ` WHERE w.id = ` + qb.Arg(id) + ` AND (w.deleted_at IS NULL OR ` +
		qb.Arg(viewer != nil && viewer.Admin) + ` OR EXISTS (SELECT 1 FROM purchases p WHERE p.wallpaper_id = w.id
			AND p.user_id = ` + qb.Arg(viewer.IDOrNil()) + `::uuid AND p.kind = 'wallpaper' AND p.status = 'active'))`
	rows, err := q.Query(ctx, sql, qb.Args()...)
	if err != nil {
		return nil, err
	}
	list, err := s.ScanWallpapers(ctx, rows, viewer)
	if err != nil {
		return nil, err
	}
	// Buyers keep seeing items they paid for, even after removal.
	if len(list) == 0 || !(CanSee(list[0].Status, list[0].Creator.ID, viewer) || list[0].Viewer.Owned) {
		return nil, httpx.NotFound("wallpaper")
	}
	return &list[0], nil
}

// DeleteWallpaper removes a wallpaper. Items someone has paid for are only
// soft-deleted (hidden, status removed) so buyers keep access; everything
// else is deleted together with its stored objects.
func (s *Service) DeleteWallpaper(ctx context.Context, id string) error {
	var keys []string
	err := s.InTx(ctx, func(tx pgx.Tx) error {
		var sold bool
		err := tx.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM purchases WHERE wallpaper_id = $1)
			FROM wallpapers WHERE id = $1 AND deleted_at IS NULL FOR UPDATE`, id).Scan(&sold)
		if IsNoRows(err) {
			return httpx.NotFound("wallpaper")
		}
		if err != nil {
			return err
		}
		if sold {
			_, err = tx.Exec(ctx, `UPDATE wallpapers SET deleted_at = now(), status = 'removed', updated_at = now() WHERE id = $1`, id)
			return err
		}
		rows, err := tx.Query(ctx, `SELECT key FROM wallpaper_assets WHERE wallpaper_id = $1`, id)
		if err != nil {
			return err
		}
		if keys, err = pgx.CollectRows(rows, pgx.RowTo[string]); err != nil {
			return err
		}
		_, err = tx.Exec(ctx, `DELETE FROM wallpapers WHERE id = $1`, id)
		return err
	})
	if err != nil {
		return err
	}
	s.deleteObjects(ctx, keys)
	return nil
}

func (s *Service) deleteObjects(ctx context.Context, keys []string) {
	for _, k := range keys {
		if err := s.Store.Delete(ctx, k); err != nil {
			s.Log.Warn("delete object", "key", k, "err", err)
		}
	}
}

// DeleteAccount deletes a user and their content, keeping financial records
// (purchases, ledger, payouts) with the user reference nulled. Counters on
// other users' wallpapers are recomputed in the same transaction.
func (s *Service) DeleteAccount(ctx context.Context, userID string) error {
	var keys []string
	err := s.InTx(ctx, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `SELECT 1 FROM users WHERE id = $1 FOR UPDATE`, userID); err != nil {
			return err
		}
		rows, err := tx.Query(ctx, `
			SELECT wallpaper_id FROM likes WHERE user_id = $1
			UNION SELECT wallpaper_id FROM favorites WHERE user_id = $1
			UNION SELECT wallpaper_id FROM comments WHERE user_id = $1`, userID)
		if err != nil {
			return err
		}
		touched, err := pgx.CollectRows(rows, pgx.RowTo[string])
		if err != nil {
			return err
		}
		// Sold wallpapers stay (soft-deleted) so buyers keep access.
		if _, err := tx.Exec(ctx, `UPDATE wallpapers SET deleted_at = now(), status = 'removed'
			WHERE creator_id = $1 AND EXISTS (SELECT 1 FROM purchases p WHERE p.wallpaper_id = wallpapers.id)`, userID); err != nil {
			return err
		}
		rows, err = tx.Query(ctx, `
			SELECT a.key FROM wallpaper_assets a JOIN wallpapers w ON w.id = a.wallpaper_id
			WHERE w.creator_id = $1 AND w.deleted_at IS NULL
			UNION SELECT up.key FROM uploads up WHERE up.user_id = $1 AND NOT EXISTS (
				-- keep files of sold wallpapers retained for their buyers
				SELECT 1 FROM wallpaper_assets ka JOIN wallpapers kw ON kw.id = ka.wallpaper_id
				WHERE ka.key = up.key AND kw.deleted_at IS NOT NULL)
			UNION SELECT avatar_key FROM users WHERE id = $1 AND avatar_key IS NOT NULL`, userID)
		if err != nil {
			return err
		}
		if keys, err = pgx.CollectRows(rows, pgx.RowTo[string]); err != nil {
			return err
		}
		// Keep the soft-deleted sold items by moving them off the user row.
		if _, err := tx.Exec(ctx, `DELETE FROM wallpapers WHERE creator_id = $1 AND deleted_at IS NULL`, userID); err != nil {
			return err
		}
		var soldLeft bool
		if err := tx.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM wallpapers WHERE creator_id = $1)`, userID).Scan(&soldLeft); err != nil {
			return err
		}
		if soldLeft {
			// creator_id is NOT NULL, so anonymize the account instead of
			// deleting the row; it can no longer sign in.
			for _, stmt := range []string{
				`DELETE FROM likes WHERE user_id = $1`,
				`DELETE FROM favorites WHERE user_id = $1`,
				`DELETE FROM comments WHERE user_id = $1`,
				`DELETE FROM follows WHERE follower_id = $1 OR followee_id = $1`,
				`DELETE FROM refresh_tokens WHERE user_id = $1`,
				`DELETE FROM admin_sessions WHERE user_id = $1`,
				`DELETE FROM uploads WHERE user_id = $1`,
				`UPDATE users SET email = NULL, password_hash = NULL, phone = NULL, apple_sub = NULL,
					display_name = '已注销用户', bio = '', avatar_key = NULL, role = 'user',
					banned_at = now(), ban_reason = 'account deleted', updated_at = now() WHERE id = $1`,
			} {
				if _, err := tx.Exec(ctx, stmt, userID); err != nil {
					return err
				}
			}
		} else if _, err := tx.Exec(ctx, `DELETE FROM users WHERE id = $1`, userID); err != nil {
			return err
		}
		if len(touched) > 0 {
			return RecountWallpapers(ctx, tx, touched)
		}
		return nil
	})
	if err != nil {
		return err
	}
	s.deleteObjects(ctx, keys)
	return nil
}

// RecountWallpapers recomputes the like/favorite/comment counters.
func RecountWallpapers(ctx context.Context, q db.Querier, ids []string) error {
	_, err := q.Exec(ctx, `UPDATE wallpapers w SET
		likes_count = (SELECT count(*) FROM likes l WHERE l.wallpaper_id = w.id),
		favorites_count = (SELECT count(*) FROM favorites f WHERE f.wallpaper_id = w.id),
		comments_count = (SELECT count(*) FROM comments c WHERE c.wallpaper_id = w.id)
		WHERE w.id = ANY($1::uuid[])`, ids)
	return err
}
