package api

import (
	"net/http"
	"strconv"

	"github.com/jackc/pgx/v5"

	"github.com/tempforAI/wallpaper/backend/internal/core"
	"github.com/tempforAI/wallpaper/backend/internal/httpx"
)

func (s *Server) adminDashboard(w http.ResponseWriter, r *http.Request) error {
	d, err := s.Svc.LoadDashboard(r.Context())
	if err != nil {
		return err
	}
	return ok(w, d)
}

func (s *Server) adminWallpapers(w http.ResponseWriter, r *http.Request) error {
	status := r.URL.Query().Get("status")
	if status == "" {
		status = "pending"
	}
	if !wallpaperStatuses[status] {
		return httpx.BadRequest("unknown status %q", status)
	}
	var q core.Query
	// The review queue is oldest first; other lists newest first.
	page, err := s.keysetWallpapers(r, &q, viewerFrom(r), listOpts{
		where: " AND w.deleted_at IS NULL AND w.status = " + q.Arg(status), sortExpr: "w.created_at", desc: status != "pending",
	})
	if err != nil {
		return err
	}
	return ok(w, page)
}

func (s *Server) adminModerate(action string) func(http.ResponseWriter, *http.Request) error {
	return func(w http.ResponseWriter, r *http.Request) error {
		id, err := pathID(r, "wallpaper")
		if err != nil {
			return err
		}
		var in struct {
			Reason string `json:"reason"`
		}
		if err := decode(w, r, &in); err != nil {
			return err
		}
		if err := s.Svc.Moderate(r.Context(), id, action, in.Reason); err != nil {
			return err
		}
		wp, err := s.Svc.GetWallpaper(r.Context(), s.DB, id, viewerFrom(r))
		if err != nil {
			return err
		}
		return ok(w, wp)
	}
}

func (s *Server) adminReports(w http.ResponseWriter, r *http.Request) error {
	status := r.URL.Query().Get("status")
	if status == "" {
		status = "open"
	}
	if status != "open" && status != "resolved" {
		return httpx.BadRequest("status must be open or resolved")
	}
	var q core.Query
	limit := pageLimit(r)
	cond, err := keyset(r, &q, "created_at", "id", false)
	if err != nil {
		return err
	}
	rows, err := s.DB.Query(r.Context(), `SELECT `+core.ReportColumns+` FROM reports WHERE status = `+q.Arg(status)+
		cond+orderBy("created_at", "id", false)+" LIMIT "+strconv.Itoa(limit+1), q.Args()...)
	if err != nil {
		return err
	}
	items, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (core.Report, error) { return core.ScanReport(row) })
	if err != nil {
		return err
	}
	page := Page[core.Report]{Items: items}
	if len(items) > limit {
		last := items[limit-1]
		page.Items = items[:limit]
		page.NextCursor = encodeCursor(keysetCursor{T: last.CreatedAt, ID: last.ID})
	}
	return ok(w, page)
}

func (s *Server) adminResolveReport(w http.ResponseWriter, r *http.Request) error {
	id, err := pathID(r, "report")
	if err != nil {
		return err
	}
	if err := s.Svc.ResolveReport(r.Context(), id, viewerFrom(r).ID); err != nil {
		return err
	}
	return noContent(w)
}

func (s *Server) adminCategories(w http.ResponseWriter, r *http.Request) error {
	rows, err := s.Svc.ListCategories(r.Context())
	if err != nil {
		return err
	}
	return ok(w, map[string]any{"items": rows})
}

func (s *Server) adminCreateCategory(w http.ResponseWriter, r *http.Request) error {
	var in core.CategoryInput
	if err := decode(w, r, &in); err != nil {
		return err
	}
	c, err := s.Svc.CreateCategory(r.Context(), in)
	if err != nil {
		return err
	}
	return created(w, c)
}

func (s *Server) adminUpdateCategory(w http.ResponseWriter, r *http.Request) error {
	id, err := pathID(r, "category")
	if err != nil {
		return err
	}
	var in core.CategoryInput
	if err := decode(w, r, &in); err != nil {
		return err
	}
	c, err := s.Svc.UpdateCategory(r.Context(), id, in)
	if err != nil {
		return err
	}
	return ok(w, c)
}

func (s *Server) adminDeleteCategory(w http.ResponseWriter, r *http.Request) error {
	id, err := pathID(r, "category")
	if err != nil {
		return err
	}
	if err := s.Svc.DeleteCategory(r.Context(), id); err != nil {
		return err
	}
	return noContent(w)
}

func (s *Server) adminBan(banned bool) func(http.ResponseWriter, *http.Request) error {
	return func(w http.ResponseWriter, r *http.Request) error {
		id, err := pathID(r, "user")
		if err != nil {
			return err
		}
		var in struct {
			Reason string `json:"reason"`
		}
		if err := decode(w, r, &in); err != nil {
			return err
		}
		if err := s.Svc.SetBanned(r.Context(), id, banned, in.Reason); err != nil {
			return err
		}
		return noContent(w)
	}
}

func (s *Server) adminPayouts(w http.ResponseWriter, r *http.Request) error {
	rows, err := s.Svc.CreatorBalances(r.Context(), 200)
	if err != nil {
		return err
	}
	return ok(w, map[string]any{"currency": s.Cfg.Catalog.Currency, "items": rows})
}

func (s *Server) adminSettlePool(w http.ResponseWriter, r *http.Request) error {
	var in struct {
		Month string `json:"month"`
	}
	if err := decode(w, r, &in); err != nil {
		return err
	}
	res, err := s.Svc.SettleMembershipPool(r.Context(), in.Month, viewerFrom(r).ID)
	if err != nil {
		return err
	}
	return ok(w, res)
}

func (s *Server) adminMarkPaid(w http.ResponseWriter, r *http.Request) error {
	var in struct {
		CreatorID string `json:"creator_id"`
	}
	if err := decode(w, r, &in); err != nil {
		return err
	}
	if !validUUID(in.CreatorID) {
		return httpx.BadRequest("invalid creator_id")
	}
	p, err := s.Svc.MarkPaid(r.Context(), in.CreatorID, viewerFrom(r).ID)
	if err != nil {
		return err
	}
	return ok(w, p)
}
