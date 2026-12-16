package api

import (
	"net/http"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/jackc/pgx/v5"

	"github.com/tempforAI/wallpaper/backend/internal/core"
	"github.com/tempforAI/wallpaper/backend/internal/httpx"
)

var (
	kinds    = map[string]bool{"static": true, "live": true, "dynamic": true}
	accesses = map[string]bool{"free": true, "membership": true, "paid": true}
)

// filters appends the category/tag/kind/access filters from the query string.
func filters(r *http.Request, q *core.Query) (string, error) {
	var b strings.Builder
	qs := r.URL.Query()
	if v := qs.Get("category"); v != "" {
		b.WriteString(" AND c.slug = " + q.Arg(v))
	}
	if v := qs.Get("tag"); v != "" {
		b.WriteString(" AND EXISTS (SELECT 1 FROM wallpaper_tags t WHERE t.wallpaper_id = w.id AND t.tag = " + q.Arg(normalizeTag(v)) + ")")
	}
	if v := qs.Get("kind"); v != "" {
		if !kinds[v] {
			return "", httpx.BadRequest("unknown kind %q", v)
		}
		b.WriteString(" AND w.kind = " + q.Arg(v))
	}
	if v := qs.Get("access"); v != "" {
		if !accesses[v] {
			return "", httpx.BadRequest("unknown access %q", v)
		}
		b.WriteString(" AND w.access = " + q.Arg(v))
	}
	return b.String(), nil
}

// engagement is the all-time weighted engagement of a wallpaper row w.
const engagement = "(w.likes_count * 3 + w.favorites_count * 4 + w.comments_count * 2 + w.downloads_count)"

func (s *Server) feed(w http.ResponseWriter, r *http.Request) error {
	v := viewerFrom(r)
	var q core.Query
	where, err := filters(r, &q)
	if err != nil {
		return err
	}
	where = publicCond + where
	tab := r.URL.Query().Get("tab")
	var page Page[core.Wallpaper]
	switch tab {
	case "latest":
		page, err = s.keysetWallpapers(r, &q, v, listOpts{where: where, sortExpr: "w.approved_at", desc: true})
	case "following":
		if v == nil {
			return httpx.ErrUnauthorized
		}
		where += " AND EXISTS (SELECT 1 FROM follows fo WHERE fo.follower_id = " + q.Arg(v.ID) + " AND fo.followee_id = w.creator_id)"
		page, err = s.keysetWallpapers(r, &q, v, listOpts{where: where, sortExpr: "w.approved_at", desc: true})
	case "popular":
		page, err = s.popular(r, &q, v, where)
	case "", "recommended":
		page, err = s.recommended(r, &q, v, where)
	default:
		return httpx.BadRequest("unknown tab %q", tab)
	}
	if err != nil {
		return err
	}
	return ok(w, page)
}

// popular ranks by weighted engagement over the last 7 days; items with
// equal recent engagement (including none at all) fall back to all-time
// engagement, then recency.
func (s *Server) popular(r *http.Request, q *core.Query, v *core.Viewer, where string) (Page[core.Wallpaper], error) {
	c, err := offsetFrom(r, s.Svc.Now())
	if err != nil {
		return Page[core.Wallpaper]{}, err
	}
	since := q.Arg(time.UnixMilli(c.T).Add(-7 * 24 * time.Hour))
	cte := `WITH recent AS (
		SELECT wallpaper_id, sum(wt) AS score FROM (
			SELECT wallpaper_id, 3 AS wt FROM likes WHERE created_at > ` + since + `
			UNION ALL SELECT wallpaper_id, 4 FROM favorites WHERE created_at > ` + since + `
			UNION ALL SELECT wallpaper_id, 2 FROM comments WHERE created_at > ` + since + `
			UNION ALL SELECT wallpaper_id, 1 FROM downloads WHERE created_at > ` + since + `
		) e GROUP BY wallpaper_id) `
	sql := cte + core.WallpaperSelect(q, v, "w.approved_at") + ` LEFT JOIN recent rc ON rc.wallpaper_id = w.id
		WHERE true` + where + ` ORDER BY COALESCE(rc.score, 0) DESC, ` + engagement + ` DESC, w.approved_at DESC, w.id DESC`
	return s.offsetWallpapers(r, q, v, sql, c)
}

// recommended ranks by time-decayed engagement:
//
//	(1 + engagement) / (age_hours + 2)^1.5 * (1 + followed + 0.5 * matching_tags)
//
// where followed is 1 when the viewer follows the creator and matching_tags
// (capped at 3) counts tags shared with wallpapers the viewer liked or
// favorited. The snapshot time is kept in the cursor so pages are stable.
func (s *Server) recommended(r *http.Request, q *core.Query, v *core.Viewer, where string) (Page[core.Wallpaper], error) {
	c, err := offsetFrom(r, s.Svc.Now())
	if err != nil {
		return Page[core.Wallpaper]{}, err
	}
	now := q.Arg(time.UnixMilli(c.T))
	boost := "1"
	cte := ""
	if v != nil {
		vid := q.Arg(v.ID) + "::uuid"
		cte = `WITH affinity AS (
			SELECT DISTINCT t.tag FROM wallpaper_tags t
			WHERE t.wallpaper_id IN (SELECT wallpaper_id FROM likes WHERE user_id = ` + vid + `
				UNION SELECT wallpaper_id FROM favorites WHERE user_id = ` + vid + `)) `
		boost = `(1 + CASE WHEN EXISTS (SELECT 1 FROM follows fo WHERE fo.follower_id = ` + vid + ` AND fo.followee_id = w.creator_id) THEN 1 ELSE 0 END
			+ 0.5 * LEAST(3, (SELECT count(*) FROM wallpaper_tags t WHERE t.wallpaper_id = w.id AND t.tag IN (SELECT tag FROM affinity))))`
	}
	score := `((1 + ` + engagement + `)::float8 / power(GREATEST(0, extract(epoch FROM (` + now + `::timestamptz - w.approved_at)) / 3600) + 2, 1.5) * ` + boost + `)`
	sql := cte + core.WallpaperSelect(q, v, "w.approved_at") + ` WHERE true` + where +
		` ORDER BY ` + score + ` DESC, w.approved_at DESC, w.id DESC`
	return s.offsetWallpapers(r, q, v, sql, c)
}

// likePattern escapes LIKE metacharacters and wraps the term in %.
func likePattern(term string) string {
	r := strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`)
	return "%" + r.Replace(term) + "%"
}

func searchTerms(raw string) ([]string, error) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return nil, httpx.BadRequest("q is required")
	}
	if utf8.RuneCountInString(raw) > 100 {
		return nil, httpx.BadRequest("q is too long")
	}
	terms := strings.Fields(strings.TrimLeft(raw, "#"))
	if len(terms) > 5 {
		terms = terms[:5]
	}
	return terms, nil
}

func (s *Server) search(w http.ResponseWriter, r *http.Request) error {
	v := viewerFrom(r)
	terms, err := searchTerms(r.URL.Query().Get("q"))
	if err != nil {
		return err
	}
	var q core.Query
	where := publicCond
	for _, t := range terms {
		p := q.Arg(likePattern(t))
		where += ` AND (w.title ILIKE ` + p + ` OR w.description ILIKE ` + p + ` OR u.display_name ILIKE ` + p +
			` OR EXISTS (SELECT 1 FROM wallpaper_tags t WHERE t.wallpaper_id = w.id AND t.tag ILIKE ` + p + `))`
	}
	if k := r.URL.Query().Get("kind"); k != "" {
		if !kinds[k] {
			return httpx.BadRequest("unknown kind %q", k)
		}
		where += " AND w.kind = " + q.Arg(k)
	}
	c, err := offsetFrom(r, s.Svc.Now())
	if err != nil {
		return err
	}
	whole := q.Arg(likePattern(strings.Join(terms, " ")))
	exactTag := q.Arg(normalizeTag(strings.Join(terms, " ")))
	sql := core.WallpaperSelect(&q, v, "w.approved_at") + ` WHERE true` + where + ` ORDER BY
		(w.title ILIKE ` + whole + `) DESC,
		EXISTS (SELECT 1 FROM wallpaper_tags t WHERE t.wallpaper_id = w.id AND t.tag = ` + exactTag + `) DESC,
		` + engagement + ` DESC, w.approved_at DESC, w.id DESC`
	page, err := s.offsetWallpapers(r, &q, v, sql, c)
	if err != nil {
		return err
	}
	return ok(w, page)
}

func (s *Server) searchUsers(w http.ResponseWriter, r *http.Request) error {
	v := viewerFrom(r)
	terms, err := searchTerms(r.URL.Query().Get("q"))
	if err != nil {
		return err
	}
	c, err := offsetFrom(r, s.Svc.Now())
	if err != nil {
		return err
	}
	var q core.Query
	pattern := q.Arg(likePattern(strings.Join(terms, " ")))
	limit := pageLimit(r)
	sql := `SELECT ` + core.ProfileSelect(q.Arg(v.IDOrNil())) + ` FROM users u
		WHERE u.banned_at IS NULL AND u.display_name ILIKE ` + pattern + `
		ORDER BY (SELECT count(*) FROM follows f WHERE f.followee_id = u.id) DESC, u.created_at, u.id
		LIMIT ` + strconv.Itoa(limit+1) + ` OFFSET ` + strconv.Itoa(c.O)
	rows, err := s.DB.Query(r.Context(), sql, q.Args()...)
	if err != nil {
		return err
	}
	items, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (core.UserProfile, error) {
		return s.Svc.ScanProfile(r.Context(), row, v)
	})
	if err != nil {
		return err
	}
	page := Page[core.UserProfile]{Items: items, NextCursor: nextOffset(c, limit, len(items))}
	if len(items) > limit {
		page.Items = items[:limit]
	}
	return ok(w, page)
}

func (s *Server) categories(w http.ResponseWriter, r *http.Request) error {
	rows, err := s.Svc.ListCategories(r.Context())
	if err != nil {
		return err
	}
	items := make([]core.Category, len(rows))
	for i, c := range rows {
		items[i] = c.Category
	}
	return ok(w, map[string]any{"items": items})
}

func (s *Server) popularTags(w http.ResponseWriter, r *http.Request) error {
	limit, err := strconv.Atoi(r.URL.Query().Get("limit"))
	if err != nil || limit <= 0 {
		limit = 30
	}
	limit = min(limit, 100)
	rows, err := s.DB.Query(r.Context(), `SELECT t.tag, count(*) FROM wallpaper_tags t
		JOIN wallpapers w ON w.id = t.wallpaper_id
		WHERE w.status = 'approved' AND w.deleted_at IS NULL
		GROUP BY t.tag ORDER BY count(*) DESC, t.tag LIMIT $1`, limit)
	if err != nil {
		return err
	}
	type tagCount struct {
		Name  string `json:"name"`
		Count int64  `json:"count"`
	}
	items, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (tagCount, error) {
		var t tagCount
		return t, row.Scan(&t.Name, &t.Count)
	})
	if err != nil {
		return err
	}
	return ok(w, map[string]any{"items": items})
}

func (s *Server) related(w http.ResponseWriter, r *http.Request) error {
	v := viewerFrom(r)
	id, err := pathID(r, "wallpaper")
	if err != nil {
		return err
	}
	if _, err := s.Svc.GetWallpaper(r.Context(), s.DB, id, v); err != nil {
		return err
	}
	c, err := offsetFrom(r, s.Svc.Now())
	if err != nil {
		return err
	}
	var q core.Query
	src := q.Arg(id) + "::uuid"
	sql := `WITH src AS (SELECT category_id, creator_id, kind FROM wallpapers WHERE id = ` + src + `),
		src_tags AS (SELECT tag FROM wallpaper_tags WHERE wallpaper_id = ` + src + `) ` +
		core.WallpaperSelect(&q, v, "w.approved_at") + ` CROSS JOIN src
		WHERE w.id <> ` + src + publicCond + `
		AND (w.category_id = src.category_id OR w.creator_id = src.creator_id
			OR EXISTS (SELECT 1 FROM wallpaper_tags t WHERE t.wallpaper_id = w.id AND t.tag IN (SELECT tag FROM src_tags)))
		ORDER BY (SELECT count(*) FROM wallpaper_tags t WHERE t.wallpaper_id = w.id AND t.tag IN (SELECT tag FROM src_tags)) DESC,
			(w.category_id IS NOT DISTINCT FROM src.category_id) DESC, (w.kind = src.kind) DESC,
			` + engagement + ` DESC, w.approved_at DESC, w.id DESC`
	page, err := s.offsetWallpapers(r, &q, v, sql, c)
	if err != nil {
		return err
	}
	return ok(w, page)
}
