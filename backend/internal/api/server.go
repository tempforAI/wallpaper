// Package api implements the /v1 JSON API described in docs/api.md.
package api

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"log/slog"
	"net/http"
	"regexp"
	"strconv"
	"strings"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/tempforAI/wallpaper/backend/internal/auth"
	"github.com/tempforAI/wallpaper/backend/internal/config"
	"github.com/tempforAI/wallpaper/backend/internal/core"
	"github.com/tempforAI/wallpaper/backend/internal/httpx"
	"github.com/tempforAI/wallpaper/backend/internal/payments"
	"github.com/tempforAI/wallpaper/backend/internal/sms"
	"github.com/tempforAI/wallpaper/backend/internal/storage"
)

// AppleIDVerifier verifies Sign in with Apple identity tokens.
type AppleIDVerifier interface {
	Verify(ctx context.Context, token string) (*auth.AppleIdentity, error)
}

// Server holds the API dependencies.
type Server struct {
	Svc        *core.Service
	DB         *pgxpool.Pool
	Cfg        *config.Config
	Store      storage.Store
	Tokens     *auth.Tokens
	SMS        sms.Provider
	AppleID    AppleIDVerifier
	AppleStore payments.AppleVerifier
	Google     payments.GoogleVerifier
	Limiter    *httpx.RateLimiter
	Log        *slog.Logger
}

type authMode int

const (
	public authMode = iota
	optional
	required
	adminOnly
)

func (s *Server) handle(mux *http.ServeMux, pattern string, mode authMode, h httpx.HandlerFunc) {
	mux.HandleFunc(pattern, httpx.Wrap(func(w http.ResponseWriter, r *http.Request) error {
		if mode != public {
			ctx, err := s.authenticate(r, mode)
			if err != nil {
				return err
			}
			r = r.WithContext(ctx)
		}
		return h(w, r)
	}))
}

// Routes registers every /v1 route and /healthz on mux.
func (s *Server) Routes(mux *http.ServeMux) {
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, r *http.Request) {
		ctx, cancel := context.WithTimeout(r.Context(), 2*time.Second)
		defer cancel()
		if err := s.DB.Ping(ctx); err != nil {
			httpx.WriteJSON(w, http.StatusServiceUnavailable, map[string]string{"status": "db_unavailable"})
			return
		}
		httpx.WriteJSON(w, http.StatusOK, map[string]string{"status": "ok"})
	})

	// Auth
	s.handle(mux, "POST /v1/auth/email/register", public, s.registerEmail)
	s.handle(mux, "POST /v1/auth/email/login", public, s.loginEmail)
	s.handle(mux, "POST /v1/auth/phone/send-code", public, s.sendCode)
	s.handle(mux, "POST /v1/auth/phone/verify", public, s.verifyPhone)
	s.handle(mux, "POST /v1/auth/apple", public, s.signInWithApple)
	s.handle(mux, "POST /v1/auth/refresh", public, s.refresh)
	s.handle(mux, "POST /v1/auth/logout", public, s.logout)

	// Me
	s.handle(mux, "GET /v1/me", required, s.getMe)
	s.handle(mux, "PATCH /v1/me", required, s.patchMe)
	s.handle(mux, "DELETE /v1/me", required, s.deleteMe)
	s.handle(mux, "POST /v1/me/link/phone", required, s.linkPhone)
	s.handle(mux, "POST /v1/me/link/email", required, s.linkEmail)
	s.handle(mux, "POST /v1/me/link/apple", required, s.linkApple)
	s.handle(mux, "GET /v1/me/wallpapers", required, s.myWallpapers)
	s.handle(mux, "GET /v1/me/favorites", required, s.myFavorites)
	s.handle(mux, "GET /v1/me/likes", required, s.myLikes)
	s.handle(mux, "GET /v1/me/downloads", required, s.myDownloads)
	s.handle(mux, "GET /v1/me/purchases", required, s.myPurchases)

	// Discovery
	s.handle(mux, "GET /v1/feed", optional, s.feed)
	s.handle(mux, "GET /v1/search", optional, s.search)
	s.handle(mux, "GET /v1/search/users", optional, s.searchUsers)
	s.handle(mux, "GET /v1/categories", public, s.categories)
	s.handle(mux, "GET /v1/tags/popular", public, s.popularTags)

	// Wallpapers
	s.handle(mux, "GET /v1/wallpapers/{id}", optional, s.getWallpaper)
	s.handle(mux, "GET /v1/wallpapers/{id}/related", optional, s.related)
	s.handle(mux, "POST /v1/wallpapers/{id}/download", optional, s.download)
	s.handle(mux, "POST /v1/wallpapers/{id}/like", required, s.like)
	s.handle(mux, "DELETE /v1/wallpapers/{id}/like", required, s.unlike)
	s.handle(mux, "POST /v1/wallpapers/{id}/favorite", required, s.favorite)
	s.handle(mux, "DELETE /v1/wallpapers/{id}/favorite", required, s.unfavorite)
	s.handle(mux, "GET /v1/wallpapers/{id}/comments", optional, s.listComments)
	s.handle(mux, "POST /v1/wallpapers/{id}/comments", required, s.createComment)
	s.handle(mux, "DELETE /v1/comments/{id}", required, s.deleteComment)
	s.handle(mux, "POST /v1/reports", required, s.createReport)

	// Publishing
	s.handle(mux, "POST /v1/uploads", required, s.createUpload)
	s.handle(mux, "POST /v1/wallpapers", required, s.createWallpaper)
	s.handle(mux, "PATCH /v1/wallpapers/{id}", required, s.patchWallpaper)
	s.handle(mux, "DELETE /v1/wallpapers/{id}", required, s.deleteWallpaper)

	// Social
	s.handle(mux, "GET /v1/users/{id}", optional, s.getUser)
	s.handle(mux, "GET /v1/users/{id}/wallpapers", optional, s.userWallpapers)
	s.handle(mux, "GET /v1/users/{id}/followers", optional, s.followers)
	s.handle(mux, "GET /v1/users/{id}/following", optional, s.following)
	s.handle(mux, "POST /v1/users/{id}/follow", required, s.follow)
	s.handle(mux, "DELETE /v1/users/{id}/follow", required, s.unfollow)

	// Store
	s.handle(mux, "GET /v1/store/products", public, s.products)
	s.handle(mux, "POST /v1/purchases/apple", required, s.purchaseApple)
	s.handle(mux, "POST /v1/purchases/google", required, s.purchaseGoogle)
	s.handle(mux, "POST /v1/purchases/mock", required, s.purchaseMock)
	s.handle(mux, "POST /v1/webhooks/apple", public, s.webhookApple)
	s.handle(mux, "POST /v1/webhooks/google", public, s.webhookGoogle)
	s.handle(mux, "GET /v1/creator/earnings", required, s.earnings)

	// Admin
	s.handle(mux, "GET /v1/admin/dashboard", adminOnly, s.adminDashboard)
	s.handle(mux, "GET /v1/admin/wallpapers", adminOnly, s.adminWallpapers)
	s.handle(mux, "POST /v1/admin/wallpapers/{id}/approve", adminOnly, s.adminModerate("approve"))
	s.handle(mux, "POST /v1/admin/wallpapers/{id}/reject", adminOnly, s.adminModerate("reject"))
	s.handle(mux, "POST /v1/admin/wallpapers/{id}/remove", adminOnly, s.adminModerate("remove"))
	s.handle(mux, "GET /v1/admin/reports", adminOnly, s.adminReports)
	s.handle(mux, "POST /v1/admin/reports/{id}/resolve", adminOnly, s.adminResolveReport)
	s.handle(mux, "GET /v1/admin/categories", adminOnly, s.adminCategories)
	s.handle(mux, "POST /v1/admin/categories", adminOnly, s.adminCreateCategory)
	s.handle(mux, "PATCH /v1/admin/categories/{id}", adminOnly, s.adminUpdateCategory)
	s.handle(mux, "DELETE /v1/admin/categories/{id}", adminOnly, s.adminDeleteCategory)
	s.handle(mux, "POST /v1/admin/users/{id}/ban", adminOnly, s.adminBan(true))
	s.handle(mux, "POST /v1/admin/users/{id}/unban", adminOnly, s.adminBan(false))
	s.handle(mux, "GET /v1/admin/payouts", adminOnly, s.adminPayouts)
	s.handle(mux, "POST /v1/admin/payouts/membership-pool", adminOnly, s.adminSettlePool)
	s.handle(mux, "POST /v1/admin/payouts/mark-paid", adminOnly, s.adminMarkPaid)

	mux.HandleFunc("/v1/", func(w http.ResponseWriter, r *http.Request) {
		httpx.WriteError(w, r, httpx.NotFound("endpoint"))
	})
}

// ---- auth context ----

type ctxKey int

const (
	viewerKey ctxKey = iota
	userKey
)

func (s *Server) authenticate(r *http.Request, mode authMode) (context.Context, error) {
	ctx := r.Context()
	h := r.Header.Get("Authorization")
	if h == "" {
		if mode == optional {
			return ctx, nil
		}
		return nil, httpx.ErrUnauthorized
	}
	token, ok := strings.CutPrefix(h, "Bearer ")
	if !ok {
		return nil, httpx.Errorf(http.StatusUnauthorized, "unauthorized", "malformed Authorization header")
	}
	userID, err := s.Tokens.Verify(strings.TrimSpace(token))
	if err != nil {
		return nil, httpx.Errorf(http.StatusUnauthorized, "unauthorized", "invalid or expired access token")
	}
	u, err := s.Svc.GetUser(ctx, s.DB, userID)
	if err != nil {
		return nil, httpx.Errorf(http.StatusUnauthorized, "unauthorized", "invalid or expired access token")
	}
	if u.BannedAt != nil {
		return nil, errBanned
	}
	v := &core.Viewer{ID: u.ID, Admin: u.Role == "admin", Member: u.MemberActive(s.Svc.Now())}
	if mode == adminOnly && !v.Admin {
		return nil, httpx.Forbidden("admin role required")
	}
	ctx = context.WithValue(ctx, viewerKey, v)
	ctx = context.WithValue(ctx, userKey, u)
	return ctx, nil
}

var errBanned = httpx.Forbidden("this account is banned")

func viewerFrom(r *http.Request) *core.Viewer {
	v, _ := r.Context().Value(viewerKey).(*core.Viewer)
	return v
}

func userFrom(r *http.Request) *core.User {
	u, _ := r.Context().Value(userKey).(*core.User)
	return u
}

func (s *Server) limit(r *http.Request, key string, n int, period time.Duration) error {
	if !s.Limiter.Allow(key+":"+httpx.ClientIP(r, s.Cfg.TrustProxyHeaders), n, period) {
		return httpx.ErrRateLimited
	}
	return nil
}

func (s *Server) limitUser(userID, key string, n int, period time.Duration) error {
	if !s.Limiter.Allow(key+":u:"+userID, n, period) {
		return httpx.ErrRateLimited
	}
	return nil
}

// ---- small helpers ----

var uuidPattern = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)

func validUUID(s string) bool { return uuidPattern.MatchString(s) }

func pathID(r *http.Request, what string) (string, error) {
	id := r.PathValue("id")
	if !validUUID(id) {
		return "", httpx.NotFound(what)
	}
	return strings.ToLower(id), nil
}

// Page is the paging envelope.
type Page[T any] struct {
	Items      []T     `json:"items"`
	NextCursor *string `json:"next_cursor"`
}

func pageLimit(r *http.Request) int {
	n, err := strconv.Atoi(r.URL.Query().Get("limit"))
	if err != nil || n <= 0 {
		return 20
	}
	return min(n, 50)
}

func encodeCursor(v any) *string {
	b, _ := json.Marshal(v)
	s := base64.RawURLEncoding.EncodeToString(b)
	return &s
}

func decodeCursor(raw string, v any) error {
	if raw == "" {
		return nil
	}
	b, err := base64.RawURLEncoding.DecodeString(raw)
	if err != nil || json.Unmarshal(b, v) != nil {
		return httpx.BadRequest("invalid cursor")
	}
	return nil
}

// keysetCursor pages by (sort time, id).
type keysetCursor struct {
	T  time.Time `json:"t"`
	ID string    `json:"id"`
}

// keyset appends the keyset condition for the cursor in r ("" if none).
func keyset(r *http.Request, q *core.Query, timeExpr, idExpr string, desc bool) (string, error) {
	var c keysetCursor
	if err := decodeCursor(r.URL.Query().Get("cursor"), &c); err != nil {
		return "", err
	}
	if c.ID == "" {
		return "", nil
	}
	if !validUUID(c.ID) {
		return "", httpx.BadRequest("invalid cursor")
	}
	op := ">"
	if desc {
		op = "<"
	}
	return " AND (" + timeExpr + ", " + idExpr + ") " + op + " (" + q.Arg(c.T) + "::timestamptz, " + q.Arg(c.ID) + "::uuid)", nil
}

func orderBy(timeExpr, idExpr string, desc bool) string {
	dir := " ASC"
	if desc {
		dir = " DESC"
	}
	return " ORDER BY " + timeExpr + dir + ", " + idExpr + dir
}

// offsetCursor pages by offset with a snapshot time for time-decayed scores.
type offsetCursor struct {
	O int   `json:"o"`
	T int64 `json:"t"`
}

func offsetFrom(r *http.Request, now time.Time) (offsetCursor, error) {
	c := offsetCursor{T: now.UnixMilli()}
	if err := decodeCursor(r.URL.Query().Get("cursor"), &c); err != nil {
		return c, err
	}
	if c.O < 0 || c.O > 10000 {
		return c, httpx.BadRequest("invalid cursor")
	}
	return c, nil
}

func nextOffset(c offsetCursor, limit, got int) *string {
	if got <= limit {
		return nil
	}
	return encodeCursor(offsetCursor{O: c.O + limit, T: c.T})
}

func decode(w http.ResponseWriter, r *http.Request, v any) error { return httpx.DecodeJSON(w, r, v) }

func ok(w http.ResponseWriter, v any) error {
	httpx.WriteJSON(w, http.StatusOK, v)
	return nil
}

func created(w http.ResponseWriter, v any) error {
	httpx.WriteJSON(w, http.StatusCreated, v)
	return nil
}

func noContent(w http.ResponseWriter) error {
	w.WriteHeader(http.StatusNoContent)
	return nil
}
