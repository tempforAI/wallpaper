package api

import (
	"net/http"
	"time"

	"github.com/jackc/pgx/v5"

	"github.com/tempforAI/wallpaper/backend/internal/core"
	"github.com/tempforAI/wallpaper/backend/internal/httpx"
)

func (s *Server) getUser(w http.ResponseWriter, r *http.Request) error {
	v := viewerFrom(r)
	id, err := pathID(r, "user")
	if err != nil {
		return err
	}
	var q core.Query
	row := s.DB.QueryRow(r.Context(), `SELECT `+core.ProfileSelect(q.Arg(v.IDOrNil()))+` FROM users u
		WHERE u.id = `+q.Arg(id)+` AND u.banned_at IS NULL`, q.Args()...)
	p, err := s.Svc.ScanProfile(r.Context(), row, v)
	if core.IsNoRows(err) {
		return httpx.NotFound("user")
	}
	if err != nil {
		return err
	}
	return ok(w, p)
}

func (s *Server) userWallpapers(w http.ResponseWriter, r *http.Request) error {
	v := viewerFrom(r)
	id, err := pathID(r, "user")
	if err != nil {
		return err
	}
	var q core.Query
	page, err := s.keysetWallpapers(r, &q, v, listOpts{
		where: publicCond + " AND w.creator_id = " + q.Arg(id), sortExpr: "w.approved_at", desc: true,
	})
	if err != nil {
		return err
	}
	return ok(w, page)
}

func (s *Server) followers(w http.ResponseWriter, r *http.Request) error {
	id, err := pathID(r, "user")
	if err != nil {
		return err
	}
	var q core.Query
	page, err := s.profilePage(r, &q, viewerFrom(r), "follows fl JOIN users u ON u.id = fl.follower_id",
		" AND fl.followee_id = "+q.Arg(id), "fl.created_at")
	if err != nil {
		return err
	}
	return ok(w, page)
}

func (s *Server) following(w http.ResponseWriter, r *http.Request) error {
	id, err := pathID(r, "user")
	if err != nil {
		return err
	}
	var q core.Query
	page, err := s.profilePage(r, &q, viewerFrom(r), "follows fl JOIN users u ON u.id = fl.followee_id",
		" AND fl.follower_id = "+q.Arg(id), "fl.created_at")
	if err != nil {
		return err
	}
	return ok(w, page)
}

func (s *Server) setFollow(w http.ResponseWriter, r *http.Request, on bool) error {
	v := viewerFrom(r)
	id, err := pathID(r, "user")
	if err != nil {
		return err
	}
	if id == v.ID {
		return httpx.BadRequest("you cannot follow yourself")
	}
	if err := s.limitUser(v.ID, "follow", 60, time.Minute); err != nil {
		return err
	}
	var followers int
	err = s.Svc.InTx(r.Context(), func(tx pgx.Tx) error {
		var exists bool
		if err := tx.QueryRow(r.Context(), `SELECT EXISTS (SELECT 1 FROM users WHERE id = $1 AND banned_at IS NULL)`, id).Scan(&exists); err != nil {
			return err
		}
		if !exists {
			return httpx.NotFound("user")
		}
		sql := `DELETE FROM follows WHERE follower_id = $1 AND followee_id = $2`
		if on {
			sql = `INSERT INTO follows (follower_id, followee_id) VALUES ($1, $2) ON CONFLICT DO NOTHING`
		}
		if _, err := tx.Exec(r.Context(), sql, v.ID, id); err != nil {
			return err
		}
		return tx.QueryRow(r.Context(), `SELECT count(*) FROM follows WHERE followee_id = $1`, id).Scan(&followers)
	})
	if err != nil {
		return err
	}
	return ok(w, map[string]any{"following": on, "followers": followers})
}

func (s *Server) follow(w http.ResponseWriter, r *http.Request) error { return s.setFollow(w, r, true) }
func (s *Server) unfollow(w http.ResponseWriter, r *http.Request) error {
	return s.setFollow(w, r, false)
}
