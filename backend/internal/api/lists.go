package api

import (
	"net/http"
	"strconv"

	"github.com/tempforAI/wallpaper/backend/internal/core"
)

// publicCond restricts listings to items everyone may see.
const publicCond = " AND w.status = 'approved' AND w.deleted_at IS NULL AND u.banned_at IS NULL"

type listOpts struct {
	joins    string // extra JOIN clauses
	where    string // conditions, each starting with " AND "
	sortExpr string // timestamptz expression used for keyset paging
	desc     bool
}

// keysetWallpapers runs a keyset-paged wallpaper listing.
func (s *Server) keysetWallpapers(r *http.Request, q *core.Query, viewer *core.Viewer, o listOpts) (Page[core.Wallpaper], error) {
	limit := pageLimit(r)
	cond, err := keyset(r, q, o.sortExpr, "w.id", o.desc)
	if err != nil {
		return Page[core.Wallpaper]{}, err
	}
	sql := core.WallpaperSelect(q, viewer, o.sortExpr) + o.joins + " WHERE true" + o.where + cond +
		orderBy(o.sortExpr, "w.id", o.desc) + " LIMIT " + strconv.Itoa(limit+1)
	rows, err := s.DB.Query(r.Context(), sql, q.Args()...)
	if err != nil {
		return Page[core.Wallpaper]{}, err
	}
	items, err := s.Svc.ScanWallpapers(r.Context(), rows, viewer)
	if err != nil {
		return Page[core.Wallpaper]{}, err
	}
	page := Page[core.Wallpaper]{Items: items}
	if len(items) > limit {
		last := items[limit-1]
		page.Items = items[:limit]
		page.NextCursor = encodeCursor(keysetCursor{T: last.SortKey, ID: last.ID})
	}
	return page, nil
}

// offsetWallpapers runs an offset-paged listing; sql must end with ORDER BY.
func (s *Server) offsetWallpapers(r *http.Request, q *core.Query, viewer *core.Viewer, sql string, c offsetCursor) (Page[core.Wallpaper], error) {
	limit := pageLimit(r)
	sql += " LIMIT " + strconv.Itoa(limit+1) + " OFFSET " + strconv.Itoa(c.O)
	rows, err := s.DB.Query(r.Context(), sql, q.Args()...)
	if err != nil {
		return Page[core.Wallpaper]{}, err
	}
	items, err := s.Svc.ScanWallpapers(r.Context(), rows, viewer)
	if err != nil {
		return Page[core.Wallpaper]{}, err
	}
	page := Page[core.Wallpaper]{Items: items, NextCursor: nextOffset(c, limit, len(items))}
	if len(items) > limit {
		page.Items = items[:limit]
	}
	return page, nil
}

// profilePage lists user profiles with keyset paging on timeExpr/u.id.
func (s *Server) profilePage(r *http.Request, q *core.Query, viewer *core.Viewer, from, where, timeExpr string) (Page[core.UserProfile], error) {
	limit := pageLimit(r)
	cond, err := keyset(r, q, timeExpr, "u.id", true)
	if err != nil {
		return Page[core.UserProfile]{}, err
	}
	sql := `SELECT ` + core.ProfileSelect(q.Arg(viewer.IDOrNil())) + `, ` + timeExpr + ` FROM ` + from +
		` WHERE u.banned_at IS NULL` + where + cond + orderBy(timeExpr, "u.id", true) + " LIMIT " + strconv.Itoa(limit+1)
	rows, err := s.DB.Query(r.Context(), sql, q.Args()...)
	if err != nil {
		return Page[core.UserProfile]{}, err
	}
	defer rows.Close()
	page := Page[core.UserProfile]{Items: []core.UserProfile{}}
	var lastKey keysetCursor
	for rows.Next() {
		var key keysetCursor
		p, err := s.Svc.ScanProfile(r.Context(), multiScan{rows, &key.T}, viewer)
		if err != nil {
			return page, err
		}
		if len(page.Items) == limit {
			page.NextCursor = encodeCursor(lastKey)
			break
		}
		key.ID = p.ID
		lastKey = key
		page.Items = append(page.Items, p)
	}
	return page, rows.Err()
}

// multiScan appends extra destinations to a Scan call.
type multiScan struct {
	row   interface{ Scan(...any) error }
	extra any
}

func (m multiScan) Scan(dest ...any) error { return m.row.Scan(append(dest, m.extra)...) }
