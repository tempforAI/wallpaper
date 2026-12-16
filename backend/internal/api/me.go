package api

import (
	"net/http"
	"strconv"
	"strings"
	"unicode/utf8"

	"github.com/jackc/pgx/v5"

	"github.com/tempforAI/wallpaper/backend/internal/auth"
	"github.com/tempforAI/wallpaper/backend/internal/core"
	"github.com/tempforAI/wallpaper/backend/internal/db"
	"github.com/tempforAI/wallpaper/backend/internal/httpx"
)

func (s *Server) meResponse(w http.ResponseWriter, r *http.Request, userID string) error {
	u, err := s.Svc.GetUser(r.Context(), s.DB, userID)
	if err != nil {
		return err
	}
	return ok(w, s.Svc.MeView(r.Context(), u))
}

func (s *Server) getMe(w http.ResponseWriter, r *http.Request) error {
	return ok(w, s.Svc.MeView(r.Context(), userFrom(r)))
}

func (s *Server) patchMe(w http.ResponseWriter, r *http.Request) error {
	var in struct {
		DisplayName *string `json:"display_name"`
		Bio         *string `json:"bio"`
		AvatarKey   *string `json:"avatar_key"`
	}
	if err := decode(w, r, &in); err != nil {
		return err
	}
	me := userFrom(r)
	if in.DisplayName != nil {
		name, err := cleanDisplayName(*in.DisplayName)
		if err != nil {
			return err
		}
		in.DisplayName = &name
	}
	if in.Bio != nil {
		b := strings.TrimSpace(*in.Bio)
		if utf8.RuneCountInString(b) > 200 {
			return httpx.BadRequest("bio must be at most 200 characters")
		}
		in.Bio = &b
	}
	if in.AvatarKey != nil {
		var exists bool
		if err := s.DB.QueryRow(r.Context(), `SELECT EXISTS (SELECT 1 FROM uploads WHERE key = $1 AND user_id = $2 AND role = 'avatar')`,
			*in.AvatarKey, me.ID).Scan(&exists); err != nil {
			return err
		}
		if !exists {
			return httpx.BadRequest("avatar_key must come from an upload with role avatar")
		}
		if _, err := s.Store.Stat(r.Context(), *in.AvatarKey); err != nil {
			return httpx.BadRequest("the avatar has not been uploaded yet")
		}
	}
	if _, err := s.DB.Exec(r.Context(), `UPDATE users SET display_name = COALESCE($2, display_name),
		bio = COALESCE($3, bio), avatar_key = COALESCE($4, avatar_key), updated_at = now() WHERE id = $1`,
		me.ID, in.DisplayName, in.Bio, in.AvatarKey); err != nil {
		return err
	}
	if in.AvatarKey != nil && me.AvatarKey != nil && *me.AvatarKey != *in.AvatarKey {
		if err := s.Store.Delete(r.Context(), *me.AvatarKey); err != nil {
			httpx.Logger(r.Context()).Warn("delete old avatar", "err", err)
		}
	}
	return s.meResponse(w, r, me.ID)
}

func (s *Server) deleteMe(w http.ResponseWriter, r *http.Request) error {
	if err := s.Svc.DeleteAccount(r.Context(), userFrom(r).ID); err != nil {
		return err
	}
	return noContent(w)
}

func (s *Server) linkPhone(w http.ResponseWriter, r *http.Request) error {
	var in struct {
		Phone string `json:"phone"`
		Code  string `json:"code"`
	}
	if err := decode(w, r, &in); err != nil {
		return err
	}
	phone := strings.TrimSpace(in.Phone)
	if err := s.consumeCode(r.Context(), phone, strings.TrimSpace(in.Code)); err != nil {
		return err
	}
	return s.link(w, r, `UPDATE users SET phone = $2, updated_at = now() WHERE id = $1`, phone)
}

func (s *Server) link(w http.ResponseWriter, r *http.Request, sql string, args ...any) error {
	me := userFrom(r)
	_, err := s.DB.Exec(r.Context(), sql, append([]any{me.ID}, args...)...)
	if db.IsUniqueViolation(err) {
		return httpx.Conflict("this sign-in method is already linked to another account")
	}
	if err != nil {
		return err
	}
	return s.meResponse(w, r, me.ID)
}

func (s *Server) linkEmail(w http.ResponseWriter, r *http.Request) error {
	var in struct {
		Email    string `json:"email"`
		Password string `json:"password"`
	}
	if err := decode(w, r, &in); err != nil {
		return err
	}
	me := userFrom(r)
	email, err := normalizeEmail(in.Email)
	if err != nil {
		return err
	}
	if err := validatePassword(in.Password); err != nil {
		return err
	}
	if me.PasswordHash != nil {
		return httpx.Conflict("this account already has an email and password")
	}
	hash, err := auth.HashPassword(in.Password)
	if err != nil {
		return err
	}
	role := me.Role
	if s.Cfg.IsAdminEmail(email) {
		role = "admin"
	}
	return s.link(w, r, `UPDATE users SET email = $2, password_hash = $3, role = $4, updated_at = now() WHERE id = $1`,
		email, hash, role)
}

func (s *Server) linkApple(w http.ResponseWriter, r *http.Request) error {
	var in struct {
		IdentityToken string `json:"identity_token"`
	}
	if err := decode(w, r, &in); err != nil {
		return err
	}
	ident, err := s.verifyApple(r.Context(), in.IdentityToken)
	if err != nil {
		return err
	}
	me := userFrom(r)
	if me.AppleSub != nil && *me.AppleSub != ident.Subject {
		return httpx.Conflict("this account is already linked to another Apple ID")
	}
	return s.link(w, r, `UPDATE users SET apple_sub = $2, updated_at = now() WHERE id = $1`, ident.Subject)
}

var wallpaperStatuses = map[string]bool{"pending": true, "approved": true, "rejected": true, "removed": true}

func (s *Server) myWallpapers(w http.ResponseWriter, r *http.Request) error {
	v := viewerFrom(r)
	var q core.Query
	where := " AND w.creator_id = " + q.Arg(v.ID) + " AND w.deleted_at IS NULL"
	if st := r.URL.Query().Get("status"); st != "" {
		if !wallpaperStatuses[st] {
			return httpx.BadRequest("unknown status %q", st)
		}
		where += " AND w.status = " + q.Arg(st)
	}
	page, err := s.keysetWallpapers(r, &q, v, listOpts{where: where, sortExpr: "w.created_at", desc: true})
	if err != nil {
		return err
	}
	return ok(w, page)
}

func (s *Server) myReactionList(w http.ResponseWriter, r *http.Request, table string) error {
	v := viewerFrom(r)
	var q core.Query
	joins := " JOIN " + table + " x ON x.wallpaper_id = w.id AND x.user_id = " + q.Arg(v.ID)
	page, err := s.keysetWallpapers(r, &q, v, listOpts{
		joins: joins, where: " AND w.deleted_at IS NULL AND (w.status = 'approved' OR w.creator_id = x.user_id)",
		sortExpr: "x.created_at", desc: true,
	})
	if err != nil {
		return err
	}
	return ok(w, page)
}

func (s *Server) myFavorites(w http.ResponseWriter, r *http.Request) error {
	return s.myReactionList(w, r, "favorites")
}

func (s *Server) myLikes(w http.ResponseWriter, r *http.Request) error {
	return s.myReactionList(w, r, "likes")
}

func (s *Server) myDownloads(w http.ResponseWriter, r *http.Request) error {
	v := viewerFrom(r)
	var q core.Query
	joins := " JOIN (SELECT wallpaper_id, max(created_at) AS last_at FROM downloads WHERE user_id = " + q.Arg(v.ID) +
		" GROUP BY wallpaper_id) d ON d.wallpaper_id = w.id"
	// Downloaded items stay listed even if later removed, as long as the
	// viewer still owns them (bought) or they are still approved.
	where := " AND (w.status = 'approved' OR w.creator_id = " + q.Arg(v.ID) + " OR EXISTS (SELECT 1 FROM purchases p WHERE p.wallpaper_id = w.id AND p.user_id = " +
		q.Arg(v.ID) + " AND p.status = 'active'))"
	page, err := s.keysetWallpapers(r, &q, v, listOpts{joins: joins, where: where, sortExpr: "d.last_at", desc: true})
	if err != nil {
		return err
	}
	return ok(w, page)
}

func (s *Server) myPurchases(w http.ResponseWriter, r *http.Request) error {
	v := viewerFrom(r)
	var q core.Query
	limit := pageLimit(r)
	cond, err := keyset(r, &q, "purchased_at", "id", true)
	if err != nil {
		return err
	}
	rows, err := s.DB.Query(r.Context(), `SELECT `+core.PurchaseColumns+` FROM purchases WHERE user_id = `+q.Arg(v.ID)+
		cond+orderBy("purchased_at", "id", true)+" LIMIT "+strconv.Itoa(limit+1), q.Args()...)
	if err != nil {
		return err
	}
	items, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (core.Purchase, error) { return s.Svc.ScanPurchase(row) })
	if err != nil {
		return err
	}
	page := Page[core.Purchase]{Items: items}
	if len(items) > limit {
		last := items[limit-1]
		page.Items = items[:limit]
		page.NextCursor = encodeCursor(keysetCursor{T: last.PurchasedAt, ID: last.ID})
	}
	return ok(w, page)
}
