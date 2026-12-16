package api

import (
	"encoding/json"
	"net/http"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/jackc/pgx/v5"

	"github.com/tempforAI/wallpaper/backend/internal/auth"
	"github.com/tempforAI/wallpaper/backend/internal/core"
	"github.com/tempforAI/wallpaper/backend/internal/db"
	"github.com/tempforAI/wallpaper/backend/internal/httpx"
	"github.com/tempforAI/wallpaper/backend/internal/storage"
)

func (s *Server) getWallpaper(w http.ResponseWriter, r *http.Request) error {
	id, err := pathID(r, "wallpaper")
	if err != nil {
		return err
	}
	wp, err := s.Svc.GetWallpaper(r.Context(), s.DB, id, viewerFrom(r))
	if err != nil {
		return err
	}
	return ok(w, wp)
}

// Asset is a downloadable asset with a signed URL.
type Asset struct {
	Role        string `json:"role"`
	URL         string `json:"url"`
	ContentType string `json:"content_type"`
	Width       *int   `json:"width"`
	Height      *int   `json:"height"`
	SizeBytes   int64  `json:"size_bytes"`
	DurationMS  *int   `json:"duration_ms"`
}

const downloadURLTTL = 15 * time.Minute

var platforms = map[string]bool{"macos": true, "ios": true, "android": true}

func (s *Server) download(w http.ResponseWriter, r *http.Request) error {
	v := viewerFrom(r)
	id, err := pathID(r, "wallpaper")
	if err != nil {
		return err
	}
	var in struct {
		Platform string `json:"platform"`
	}
	if err := decode(w, r, &in); err != nil {
		return err
	}
	platform := strings.ToLower(strings.TrimSpace(in.Platform))
	if platform == "" {
		platform = "unknown"
	} else if !platforms[platform] {
		return httpx.BadRequest("platform must be macos, ios or android")
	}
	if v == nil {
		if err := s.limit(r, "download-anon", 60, time.Minute); err != nil {
			return err
		}
	} else if err := s.limitUser(v.ID, "download", 120, time.Minute); err != nil {
		return err
	}

	var creatorID, access, status string
	var deleted *time.Time
	err = s.DB.QueryRow(r.Context(), `SELECT creator_id, access, status, deleted_at FROM wallpapers WHERE id = $1`, id).
		Scan(&creatorID, &access, &status, &deleted)
	if core.IsNoRows(err) {
		return httpx.NotFound("wallpaper")
	}
	if err != nil {
		return err
	}
	owned := false
	if v != nil {
		if err := s.DB.QueryRow(r.Context(), `SELECT EXISTS (SELECT 1 FROM purchases WHERE user_id = $1 AND wallpaper_id = $2
			AND kind = 'wallpaper' AND status = 'active')`, v.ID, id).Scan(&owned); err != nil {
			return err
		}
	}
	privileged := v != nil && (v.Admin || v.ID == creatorID)
	visible := (status == "approved" && deleted == nil) || privileged || owned
	if !visible {
		return httpx.NotFound("wallpaper")
	}
	if access != "free" && v == nil {
		return httpx.ErrUnauthorized
	}
	if !core.Entitled(access, creatorID, v, owned) {
		if access == "membership" {
			return httpx.Errorf(http.StatusPaymentRequired, "payment_required", "an active membership is required")
		}
		return httpx.Errorf(http.StatusPaymentRequired, "payment_required", "this wallpaper must be purchased")
	}

	rows, err := s.DB.Query(r.Context(), `SELECT role, key, content_type, width, height, size_bytes, duration_ms
		FROM wallpaper_assets WHERE wallpaper_id = $1 ORDER BY role`, id)
	if err != nil {
		return err
	}
	type assetRow struct {
		Asset
		key string
	}
	list, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (assetRow, error) {
		var a assetRow
		return a, row.Scan(&a.Role, &a.key, &a.ContentType, &a.Width, &a.Height, &a.SizeBytes, &a.DurationMS)
	})
	if err != nil {
		return err
	}
	assets := make([]Asset, 0, len(list))
	for _, a := range list {
		if a.URL, err = s.Store.PresignGet(r.Context(), a.key, downloadURLTTL); err != nil {
			return err
		}
		assets = append(assets, a.Asset)
	}

	// Record the download; the public counter counts each user at most once
	// a day (anonymous downloads are rate limited per IP instead).
	member := v != nil && v.Member && access == "membership" && v.ID != creatorID
	err = s.Svc.InTx(r.Context(), func(tx pgx.Tx) error {
		count := true
		if v != nil {
			if err := tx.QueryRow(r.Context(), `SELECT NOT EXISTS (SELECT 1 FROM downloads WHERE user_id = $1 AND wallpaper_id = $2
				AND created_at > now() - interval '24 hours')`, v.ID, id).Scan(&count); err != nil {
				return err
			}
		}
		if _, err := tx.Exec(r.Context(), `INSERT INTO downloads (wallpaper_id, user_id, platform, member_download)
			VALUES ($1, $2, $3, $4)`, id, v.IDOrNil(), platform, member); err != nil {
			return err
		}
		if count {
			_, err := tx.Exec(r.Context(), `UPDATE wallpapers SET downloads_count = downloads_count + 1 WHERE id = $1`, id)
			return err
		}
		return nil
	})
	if err != nil {
		return err
	}
	return ok(w, map[string]any{"assets": assets, "expires_at": s.Svc.Now().Add(downloadURLTTL).Truncate(time.Second)})
}

// ensureVisible locks the wallpaper row (FOR SHARE) and checks that the
// viewer may see it.
func (s *Server) ensureVisible(r *http.Request, tx pgx.Tx, id string) error {
	v := viewerFrom(r)
	var status, creator string
	err := tx.QueryRow(r.Context(), `SELECT status, creator_id FROM wallpapers WHERE id = $1 AND deleted_at IS NULL FOR SHARE`, id).
		Scan(&status, &creator)
	if core.IsNoRows(err) || (err == nil && !core.CanSee(status, creator, v)) {
		return httpx.NotFound("wallpaper")
	}
	return err
}

// toggle adds or removes a like/favorite and keeps the counter in sync.
func (s *Server) toggle(w http.ResponseWriter, r *http.Request, table, counter, flag, countKey string, on bool) error {
	v := viewerFrom(r)
	id, err := pathID(r, "wallpaper")
	if err != nil {
		return err
	}
	if err := s.limitUser(v.ID, "react", 120, time.Minute); err != nil {
		return err
	}
	var count int
	err = s.Svc.InTx(r.Context(), func(tx pgx.Tx) error {
		if err := s.ensureVisible(r, tx, id); err != nil {
			return err
		}
		var sql, delta string
		if on {
			sql = `INSERT INTO ` + table + ` (user_id, wallpaper_id) VALUES ($1, $2) ON CONFLICT DO NOTHING`
			delta = "+ 1"
		} else {
			sql = `DELETE FROM ` + table + ` WHERE user_id = $1 AND wallpaper_id = $2`
			delta = "- 1"
		}
		tag, err := tx.Exec(r.Context(), sql, v.ID, id)
		if err != nil {
			return err
		}
		if tag.RowsAffected() == 0 {
			return tx.QueryRow(r.Context(), `SELECT `+counter+` FROM wallpapers WHERE id = $1`, id).Scan(&count)
		}
		return tx.QueryRow(r.Context(), `UPDATE wallpapers SET `+counter+` = GREATEST(0, `+counter+` `+delta+`)
			WHERE id = $1 RETURNING `+counter, id).Scan(&count)
	})
	if err != nil {
		return err
	}
	return ok(w, map[string]any{flag: on, countKey: count})
}

func (s *Server) like(w http.ResponseWriter, r *http.Request) error {
	return s.toggle(w, r, "likes", "likes_count", "liked", "likes", true)
}

func (s *Server) unlike(w http.ResponseWriter, r *http.Request) error {
	return s.toggle(w, r, "likes", "likes_count", "liked", "likes", false)
}

func (s *Server) favorite(w http.ResponseWriter, r *http.Request) error {
	return s.toggle(w, r, "favorites", "favorites_count", "favorited", "favorites", true)
}

func (s *Server) unfavorite(w http.ResponseWriter, r *http.Request) error {
	return s.toggle(w, r, "favorites", "favorites_count", "favorited", "favorites", false)
}

// ---- comments ----

// Comment is the public comment object.
type Comment struct {
	ID          string           `json:"id"`
	WallpaperID string           `json:"wallpaper_id"`
	ParentID    *string          `json:"parent_id"`
	Body        string           `json:"body"`
	User        core.UserSummary `json:"user"`
	CreatedAt   time.Time        `json:"created_at"`
	CanDelete   bool             `json:"can_delete"`
}

const commentColumns = `c.id, c.wallpaper_id, c.parent_id, c.body, c.created_at, u.id, u.display_name, u.avatar_key`

func (s *Server) scanComment(r *http.Request, row interface{ Scan(...any) error }) (Comment, error) {
	var c Comment
	var avatar *string
	err := row.Scan(&c.ID, &c.WallpaperID, &c.ParentID, &c.Body, &c.CreatedAt, &c.User.ID, &c.User.DisplayName, &avatar)
	if err != nil {
		return c, err
	}
	c.User.AvatarURL = s.Svc.Summary(r.Context(), c.User.ID, c.User.DisplayName, avatar).AvatarURL
	v := viewerFrom(r)
	c.CanDelete = v != nil && (v.Admin || v.ID == c.User.ID)
	return c, nil
}

func (s *Server) listComments(w http.ResponseWriter, r *http.Request) error {
	id, err := pathID(r, "wallpaper")
	if err != nil {
		return err
	}
	if _, err := s.Svc.GetWallpaper(r.Context(), s.DB, id, viewerFrom(r)); err != nil {
		return err
	}
	var q core.Query
	limit := pageLimit(r)
	cond, err := keyset(r, &q, "c.created_at", "c.id", true)
	if err != nil {
		return err
	}
	rows, err := s.DB.Query(r.Context(), `SELECT `+commentColumns+` FROM comments c JOIN users u ON u.id = c.user_id
		WHERE c.wallpaper_id = `+q.Arg(id)+` AND u.banned_at IS NULL`+cond+orderBy("c.created_at", "c.id", true)+
		" LIMIT "+strconv.Itoa(limit+1), q.Args()...)
	if err != nil {
		return err
	}
	items, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (Comment, error) { return s.scanComment(r, row) })
	if err != nil {
		return err
	}
	page := Page[Comment]{Items: items}
	if len(items) > limit {
		last := items[limit-1]
		page.Items = items[:limit]
		page.NextCursor = encodeCursor(keysetCursor{T: last.CreatedAt, ID: last.ID})
	}
	return ok(w, page)
}

func (s *Server) createComment(w http.ResponseWriter, r *http.Request) error {
	v := viewerFrom(r)
	id, err := pathID(r, "wallpaper")
	if err != nil {
		return err
	}
	var in struct {
		Body     string  `json:"body"`
		ParentID *string `json:"parent_id"`
	}
	if err := decode(w, r, &in); err != nil {
		return err
	}
	body := strings.TrimSpace(in.Body)
	if n := utf8.RuneCountInString(body); n < 1 || n > 500 {
		return httpx.BadRequest("body must be 1-500 characters")
	}
	if err := s.limitUser(v.ID, "comment", 10, time.Minute); err != nil {
		return err
	}
	var c Comment
	err = s.Svc.InTx(r.Context(), func(tx pgx.Tx) error {
		if err := s.ensureVisible(r, tx, id); err != nil {
			return err
		}
		var parent *string
		if in.ParentID != nil && *in.ParentID != "" {
			if !validUUID(*in.ParentID) {
				return httpx.BadRequest("invalid parent_id")
			}
			// Replies are kept two levels deep: replying to a reply attaches
			// to its top-level comment.
			var top string
			err := tx.QueryRow(r.Context(), `SELECT COALESCE(parent_id, id) FROM comments WHERE id = $1 AND wallpaper_id = $2`,
				*in.ParentID, id).Scan(&top)
			if core.IsNoRows(err) {
				return httpx.BadRequest("parent comment not found on this wallpaper")
			}
			if err != nil {
				return err
			}
			parent = &top
		}
		row := tx.QueryRow(r.Context(), `WITH ins AS (
			INSERT INTO comments (wallpaper_id, user_id, parent_id, body) VALUES ($1, $2, $3, $4) RETURNING *)
			SELECT `+commentColumns+` FROM ins c JOIN users u ON u.id = c.user_id`, id, v.ID, parent, body)
		var err error
		if c, err = s.scanComment(r, row); err != nil {
			return err
		}
		_, err = tx.Exec(r.Context(), `UPDATE wallpapers SET comments_count = comments_count + 1 WHERE id = $1`, id)
		return err
	})
	if err != nil {
		return err
	}
	return created(w, c)
}

func (s *Server) deleteComment(w http.ResponseWriter, r *http.Request) error {
	v := viewerFrom(r)
	id, err := pathID(r, "comment")
	if err != nil {
		return err
	}
	err = s.Svc.InTx(r.Context(), func(tx pgx.Tx) error {
		var author, wallpaperID string
		err := tx.QueryRow(r.Context(), `SELECT user_id, wallpaper_id FROM comments WHERE id = $1 FOR UPDATE`, id).Scan(&author, &wallpaperID)
		if core.IsNoRows(err) {
			return httpx.NotFound("comment")
		}
		if err != nil {
			return err
		}
		if author != v.ID && !v.Admin {
			return httpx.Forbidden("only the author or an admin can delete this comment")
		}
		if _, err := tx.Exec(r.Context(), `DELETE FROM comments WHERE id = $1`, id); err != nil {
			return err
		}
		return core.RecountWallpapers(r.Context(), tx, []string{wallpaperID})
	})
	if err != nil {
		return err
	}
	return noContent(w)
}

// ---- reports ----

func (s *Server) createReport(w http.ResponseWriter, r *http.Request) error {
	v := viewerFrom(r)
	var in struct {
		TargetType string `json:"target_type"`
		TargetID   string `json:"target_id"`
		Reason     string `json:"reason"`
	}
	if err := decode(w, r, &in); err != nil {
		return err
	}
	reason := strings.TrimSpace(in.Reason)
	if n := utf8.RuneCountInString(reason); n < 1 || n > 500 {
		return httpx.BadRequest("reason must be 1-500 characters")
	}
	table := map[string]string{"wallpaper": "wallpapers", "comment": "comments", "user": "users"}[in.TargetType]
	if table == "" {
		return httpx.BadRequest("target_type must be wallpaper, comment or user")
	}
	if !validUUID(in.TargetID) {
		return httpx.BadRequest("invalid target_id")
	}
	if err := s.limitUser(v.ID, "report", 20, time.Hour); err != nil {
		return err
	}
	var exists bool
	if err := s.DB.QueryRow(r.Context(), `SELECT EXISTS (SELECT 1 FROM `+table+` WHERE id = $1)`, in.TargetID).Scan(&exists); err != nil {
		return err
	}
	if !exists {
		return httpx.NotFound(in.TargetType)
	}
	rep, err := core.ScanReport(s.DB.QueryRow(r.Context(), `
		WITH existing AS (
			SELECT `+core.ReportColumns+` FROM reports
			WHERE reporter_id = $1 AND target_type = $2 AND target_id = $3 AND status = 'open' LIMIT 1),
		ins AS (
			INSERT INTO reports (reporter_id, target_type, target_id, reason)
			SELECT $1, $2, $3, $4 WHERE NOT EXISTS (SELECT 1 FROM existing)
			RETURNING `+core.ReportColumns+`)
		SELECT * FROM ins UNION ALL SELECT * FROM existing`, v.ID, in.TargetType, in.TargetID, reason))
	if err != nil {
		return err
	}
	return created(w, rep)
}

// ---- publishing ----

var (
	imageTypes = map[string]bool{"image/jpeg": true, "image/png": true, "image/heic": true, "image/webp": true}
	videoTypes = map[string]bool{"video/mp4": true, "video/quicktime": true}
	videoRoles = map[string]bool{"video": true, "live_photo_video": true, "preview_video": true}
	imageRoles = map[string]bool{"original": true, "live_photo_image": true, "preview": true, "thumbnail": true, "avatar": true}
)

const (
	maxImageBytes = 50 << 20
	maxVideoBytes = 300 << 20
)

func checkRoleType(role, contentType string, size int64) error {
	switch {
	case imageRoles[role]:
		if !imageTypes[contentType] {
			return httpx.BadRequest("role %s requires an image content type", role)
		}
		if size > maxImageBytes {
			return httpx.BadRequest("images are limited to 50 MB")
		}
	case videoRoles[role]:
		if !videoTypes[contentType] {
			return httpx.BadRequest("role %s requires a video content type", role)
		}
		if size > maxVideoBytes {
			return httpx.BadRequest("videos are limited to 300 MB")
		}
	default:
		return httpx.BadRequest("unknown role %q", role)
	}
	if size <= 0 {
		return httpx.BadRequest("size_bytes must be positive")
	}
	return nil
}

func maxSizeFor(role string) int64 {
	if videoRoles[role] {
		return maxVideoBytes
	}
	return maxImageBytes
}

func uploadPrefix(userID string) string { return "uploads/" + userID + "/" }

func (s *Server) createUpload(w http.ResponseWriter, r *http.Request) error {
	v := viewerFrom(r)
	var in struct {
		Filename    string `json:"filename"`
		ContentType string `json:"content_type"`
		SizeBytes   int64  `json:"size_bytes"`
		Role        string `json:"role"`
	}
	if err := decode(w, r, &in); err != nil {
		return err
	}
	in.ContentType = strings.ToLower(strings.TrimSpace(in.ContentType))
	if err := checkRoleType(in.Role, in.ContentType, in.SizeBytes); err != nil {
		return err
	}
	if err := s.limitUser(v.ID, "upload", 300, time.Hour); err != nil {
		return err
	}
	key := uploadPrefix(v.ID) + in.Role + "/" + auth.RandomToken(16) + storage.ExtensionFor(in.ContentType)
	ttl := 30 * time.Minute
	url, headers, err := s.Store.PresignPut(r.Context(), key, in.ContentType, in.SizeBytes, ttl)
	if err != nil {
		return err
	}
	if _, err := s.DB.Exec(r.Context(), `INSERT INTO uploads (key, user_id, role, content_type, size_bytes)
		VALUES ($1, $2, $3, $4, $5)`, key, v.ID, in.Role, in.ContentType, in.SizeBytes); err != nil {
		return err
	}
	return ok(w, map[string]any{
		"key": key, "upload_url": url, "method": "PUT", "headers": headers,
		"expires_at": s.Svc.Now().Add(ttl).Truncate(time.Second),
	})
}

// normalizeTag lowercases and trims a tag ("#Ocean " -> "ocean").
func normalizeTag(t string) string {
	return strings.ToLower(strings.TrimSpace(strings.TrimLeft(strings.TrimSpace(t), "#")))
}

func cleanTags(in []string) ([]string, error) {
	seen := map[string]bool{}
	out := []string{}
	for _, t := range in {
		t = normalizeTag(t)
		if t == "" || seen[t] {
			continue
		}
		if utf8.RuneCountInString(t) > 32 || strings.ContainsAny(t, ",\n\r\t") {
			return nil, httpx.BadRequest("tags must be at most 32 characters without commas")
		}
		seen[t] = true
		out = append(out, t)
	}
	if len(out) > 10 {
		return nil, httpx.BadRequest("at most 10 tags")
	}
	return out, nil
}

func cleanTitle(t string) (string, error) {
	t = strings.TrimSpace(t)
	if n := utf8.RuneCountInString(t); n < 1 || n > 80 {
		return "", httpx.BadRequest("title must be 1-80 characters")
	}
	return t, nil
}

func cleanDescription(d string) (string, error) {
	d = strings.TrimSpace(d)
	if utf8.RuneCountInString(d) > 1000 {
		return "", httpx.BadRequest("description must be at most 1000 characters")
	}
	return d, nil
}

type assetInput struct {
	Role        string `json:"role"`
	Key         string `json:"key"`
	ContentType string `json:"content_type"`
	Width       *int   `json:"width"`
	Height      *int   `json:"height"`
	SizeBytes   int64  `json:"size_bytes"`
	DurationMS  *int   `json:"duration_ms"`
}

func (s *Server) createWallpaper(w http.ResponseWriter, r *http.Request) error {
	v := viewerFrom(r)
	var in struct {
		Title       string       `json:"title"`
		Description string       `json:"description"`
		Kind        string       `json:"kind"`
		CategoryID  *string      `json:"category_id"`
		Tags        []string     `json:"tags"`
		Access      string       `json:"access"`
		PriceTier   *string      `json:"price_tier"`
		Assets      []assetInput `json:"assets"`
	}
	if err := decode(w, r, &in); err != nil {
		return err
	}
	title, err := cleanTitle(in.Title)
	if err != nil {
		return err
	}
	desc, err := cleanDescription(in.Description)
	if err != nil {
		return err
	}
	if !kinds[in.Kind] {
		return httpx.BadRequest("kind must be static, live or dynamic")
	}
	if in.Access == "" {
		in.Access = "free"
	}
	if !accesses[in.Access] {
		return httpx.BadRequest("access must be free, membership or paid")
	}
	var tier *string
	if in.Access == "paid" {
		if in.PriceTier == nil {
			return httpx.BadRequest("price_tier is required for paid wallpapers")
		}
		if _, ok := s.Cfg.Catalog.Tier(*in.PriceTier); !ok {
			return httpx.BadRequest("unknown price_tier %q", *in.PriceTier)
		}
		tier = in.PriceTier
	}
	tags, err := cleanTags(in.Tags)
	if err != nil {
		return err
	}
	if in.CategoryID != nil && *in.CategoryID == "" {
		in.CategoryID = nil
	}
	if in.CategoryID != nil && !validUUID(*in.CategoryID) {
		return httpx.BadRequest("invalid category_id")
	}

	// Validate assets.
	byRole := map[string]*assetInput{}
	for i := range in.Assets {
		a := &in.Assets[i]
		if a.Role == "avatar" {
			return httpx.BadRequest("avatar uploads cannot be used as wallpaper assets")
		}
		if err := checkRoleType(a.Role, a.ContentType, max(a.SizeBytes, 1)); err != nil {
			return err
		}
		if byRole[a.Role] != nil {
			return httpx.BadRequest("duplicate asset role %s", a.Role)
		}
		if !strings.HasPrefix(a.Key, uploadPrefix(v.ID)) || !storage.ValidKey(a.Key) {
			return httpx.BadRequest("asset key %q does not belong to your uploads", a.Key)
		}
		byRole[a.Role] = a
	}
	if byRole["thumbnail"] == nil {
		return httpx.BadRequest("a thumbnail asset is required")
	}
	main := "original"
	if in.Kind == "live" {
		main = "video"
	}
	if byRole[main] == nil {
		return httpx.BadRequest("a %s asset is required for %s wallpapers", main, in.Kind)
	}
	if err := s.limitUser(v.ID, "publish", 60, 24*time.Hour); err != nil {
		return err
	}
	for _, a := range byRole {
		var role, ct string
		err := s.DB.QueryRow(r.Context(), `SELECT role, content_type FROM uploads WHERE key = $1 AND user_id = $2`, a.Key, v.ID).Scan(&role, &ct)
		if core.IsNoRows(err) {
			return httpx.BadRequest("unknown upload key %q", a.Key)
		}
		if err != nil {
			return err
		}
		if role != a.Role || ct != a.ContentType {
			return httpx.BadRequest("asset %s does not match its upload (role %s, %s)", a.Key, role, ct)
		}
		info, err := s.Store.Stat(r.Context(), a.Key)
		if err != nil {
			return httpx.BadRequest("asset %s has not been uploaded", a.Key)
		}
		if info.Size > maxSizeFor(a.Role) {
			return httpx.BadRequest("asset %s is too large", a.Key)
		}
		a.SizeBytes = info.Size // trust the stored object, not the client
		for _, n := range []*int{a.Width, a.Height, a.DurationMS} {
			if n != nil && (*n < 0 || *n > 1_000_000_000) {
				return httpx.BadRequest("invalid asset dimensions")
			}
		}
	}
	mainAsset := byRole[main]
	width, height := deref(mainAsset.Width), deref(mainAsset.Height)
	var duration *int
	if in.Kind == "live" {
		duration = mainAsset.DurationMS
	}

	var id string
	err = s.Svc.InTx(r.Context(), func(tx pgx.Tx) error {
		if in.CategoryID != nil {
			var ok bool
			if err := tx.QueryRow(r.Context(), `SELECT EXISTS (SELECT 1 FROM categories WHERE id = $1)`, *in.CategoryID).Scan(&ok); err != nil {
				return err
			}
			if !ok {
				return httpx.BadRequest("unknown category_id")
			}
		}
		if err := tx.QueryRow(r.Context(), `INSERT INTO wallpapers
			(creator_id, title, description, kind, access, price_tier, width, height, duration_ms, category_id)
			VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10) RETURNING id`,
			v.ID, title, desc, in.Kind, in.Access, tier, width, height, duration, in.CategoryID).Scan(&id); err != nil {
			return err
		}
		for _, a := range byRole {
			_, err := tx.Exec(r.Context(), `INSERT INTO wallpaper_assets
				(wallpaper_id, role, key, content_type, width, height, size_bytes, duration_ms)
				VALUES ($1, $2, $3, $4, $5, $6, $7, $8)`, id, a.Role, a.Key, a.ContentType, a.Width, a.Height, a.SizeBytes, a.DurationMS)
			if err != nil {
				if db.IsUniqueViolation(err) {
					return httpx.Conflict("asset " + a.Key + " is already used by another wallpaper")
				}
				return err
			}
		}
		return setTags(r, tx, id, tags)
	})
	if err != nil {
		return err
	}
	wp, err := s.Svc.GetWallpaper(r.Context(), s.DB, id, v)
	if err != nil {
		return err
	}
	return created(w, wp)
}

func setTags(r *http.Request, tx pgx.Tx, id string, tags []string) error {
	if _, err := tx.Exec(r.Context(), `DELETE FROM wallpaper_tags WHERE wallpaper_id = $1`, id); err != nil {
		return err
	}
	if len(tags) == 0 {
		return nil
	}
	_, err := tx.Exec(r.Context(), `INSERT INTO wallpaper_tags (wallpaper_id, tag) SELECT $1, unnest($2::text[])`, id, tags)
	return err
}

func deref(p *int) int {
	if p == nil {
		return 0
	}
	return *p
}

func (s *Server) patchWallpaper(w http.ResponseWriter, r *http.Request) error {
	v := viewerFrom(r)
	id, err := pathID(r, "wallpaper")
	if err != nil {
		return err
	}
	var in struct {
		Title       *string         `json:"title"`
		Description *string         `json:"description"`
		Tags        *[]string       `json:"tags"`
		CategoryID  json.RawMessage `json:"category_id"`
	}
	if err := decode(w, r, &in); err != nil {
		return err
	}
	if in.Title != nil {
		t, err := cleanTitle(*in.Title)
		if err != nil {
			return err
		}
		in.Title = &t
	}
	if in.Description != nil {
		d, err := cleanDescription(*in.Description)
		if err != nil {
			return err
		}
		in.Description = &d
	}
	var tags []string
	if in.Tags != nil {
		if tags, err = cleanTags(*in.Tags); err != nil {
			return err
		}
	}
	setCategory, clearCategory := false, false
	var categoryID string
	if len(in.CategoryID) > 0 {
		if string(in.CategoryID) == "null" {
			clearCategory = true
		} else if json.Unmarshal(in.CategoryID, &categoryID) != nil || !validUUID(categoryID) {
			return httpx.BadRequest("invalid category_id")
		} else {
			setCategory = true
		}
	}
	err = s.Svc.InTx(r.Context(), func(tx pgx.Tx) error {
		var creator string
		err := tx.QueryRow(r.Context(), `SELECT creator_id FROM wallpapers WHERE id = $1 AND deleted_at IS NULL FOR UPDATE`, id).Scan(&creator)
		if core.IsNoRows(err) {
			return httpx.NotFound("wallpaper")
		}
		if err != nil {
			return err
		}
		if creator != v.ID {
			return httpx.Forbidden("only the creator can edit this wallpaper")
		}
		if setCategory {
			var ok bool
			if err := tx.QueryRow(r.Context(), `SELECT EXISTS (SELECT 1 FROM categories WHERE id = $1)`, categoryID).Scan(&ok); err != nil {
				return err
			}
			if !ok {
				return httpx.BadRequest("unknown category_id")
			}
		}
		if _, err := tx.Exec(r.Context(), `UPDATE wallpapers SET
			title = COALESCE($2, title), description = COALESCE($3, description),
			category_id = CASE WHEN $4 THEN NULL WHEN $5 THEN $6::uuid ELSE category_id END,
			updated_at = now() WHERE id = $1`,
			id, in.Title, in.Description, clearCategory, setCategory, nullIfEmpty(categoryID)); err != nil {
			return err
		}
		if in.Tags != nil {
			return setTags(r, tx, id, tags)
		}
		return nil
	})
	if err != nil {
		return err
	}
	wp, err := s.Svc.GetWallpaper(r.Context(), s.DB, id, v)
	if err != nil {
		return err
	}
	return ok(w, wp)
}

func nullIfEmpty(s string) any {
	if s == "" {
		return nil
	}
	return s
}

func (s *Server) deleteWallpaper(w http.ResponseWriter, r *http.Request) error {
	v := viewerFrom(r)
	id, err := pathID(r, "wallpaper")
	if err != nil {
		return err
	}
	var creator string
	err = s.DB.QueryRow(r.Context(), `SELECT creator_id FROM wallpapers WHERE id = $1 AND deleted_at IS NULL`, id).Scan(&creator)
	if core.IsNoRows(err) {
		return httpx.NotFound("wallpaper")
	}
	if err != nil {
		return err
	}
	if creator != v.ID && !v.Admin {
		return httpx.Forbidden("only the creator or an admin can delete this wallpaper")
	}
	if err := s.Svc.DeleteWallpaper(r.Context(), id); err != nil {
		return err
	}
	return noContent(w)
}
