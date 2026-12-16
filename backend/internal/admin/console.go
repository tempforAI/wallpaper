// Package admin implements the server-rendered admin console at /admin.
// Sessions are opaque cookie tokens stored hashed in admin_sessions; every
// POST form carries the session's CSRF token.
package admin

import (
	"context"
	"crypto/hmac"
	"embed"
	"errors"
	"fmt"
	"html/template"
	"log/slog"
	"net/http"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/tempforAI/wallpaper/backend/internal/auth"
	"github.com/tempforAI/wallpaper/backend/internal/config"
	"github.com/tempforAI/wallpaper/backend/internal/core"
	"github.com/tempforAI/wallpaper/backend/internal/httpx"
)

//go:embed templates/*.html
var templateFS embed.FS

const (
	sessionCookie = "wp_admin"
	loginCSRF     = "wp_admin_login"
	sessionTTL    = 12 * time.Hour
)

// Console is the admin web console.
type Console struct {
	Svc     *core.Service
	DB      *pgxpool.Pool
	Cfg     *config.Config
	Log     *slog.Logger
	Limiter *httpx.RateLimiter
	pages   map[string]*template.Template
}

// New parses the templates and returns a console.
func New(svc *core.Service, limiter *httpx.RateLimiter) (*Console, error) {
	funcs := template.FuncMap{
		"money": func(cents int64) string {
			sign := ""
			if cents < 0 {
				sign, cents = "-", -cents
			}
			return fmt.Sprintf("%s¥%d.%02d", sign, cents/100, cents%100)
		},
		"time": func(t any) string {
			switch v := t.(type) {
			case time.Time:
				return v.In(cstZone).Format("2006-01-02 15:04")
			case *time.Time:
				if v == nil {
					return "—"
				}
				return v.In(cstZone).Format("2006-01-02 15:04")
			}
			return ""
		},
		"deref": func(s *string) string {
			if s == nil {
				return ""
			}
			return *s
		},
		"statusLabel": func(s string) string { return statusLabels[s] },
		"add":         func(a, b int) int { return a + b },
	}
	pages := map[string]*template.Template{}
	for _, p := range []string{"login", "dashboard", "review", "reports", "categories", "users", "payouts"} {
		t, err := template.New("layout.html").Funcs(funcs).ParseFS(templateFS, "templates/layout.html", "templates/"+p+".html")
		if err != nil {
			return nil, fmt.Errorf("parse admin template %s: %w", p, err)
		}
		pages[p] = t
	}
	return &Console{Svc: svc, DB: svc.DB, Cfg: svc.Cfg, Log: svc.Log, Limiter: limiter, pages: pages}, nil
}

var uuidPattern = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)

var cstZone = time.FixedZone("CST", 8*3600)

var statusLabels = map[string]string{
	"pending": "待审核", "approved": "已通过", "rejected": "已驳回", "removed": "已下架",
	"open": "待处理", "resolved": "已处理",
}

// Routes registers the console routes.
func (c *Console) Routes(mux *http.ServeMux) {
	mux.HandleFunc("GET /admin/login", c.loginPage)
	mux.HandleFunc("POST /admin/login", c.login)
	mux.HandleFunc("POST /admin/logout", c.authed(c.logout))
	mux.HandleFunc("GET /admin", c.authed(c.dashboard))
	mux.HandleFunc("GET /admin/{$}", c.authed(c.dashboard))
	mux.HandleFunc("GET /admin/review", c.authed(c.review))
	mux.HandleFunc("POST /admin/wallpapers/{id}/{action}", c.authed(c.moderate))
	mux.HandleFunc("GET /admin/reports", c.authed(c.reports))
	mux.HandleFunc("POST /admin/reports/{id}/resolve", c.authed(c.resolveReport))
	mux.HandleFunc("GET /admin/categories", c.authed(c.categories))
	mux.HandleFunc("POST /admin/categories", c.authed(c.createCategory))
	mux.HandleFunc("POST /admin/categories/{id}", c.authed(c.updateCategory))
	mux.HandleFunc("POST /admin/categories/{id}/delete", c.authed(c.deleteCategory))
	mux.HandleFunc("GET /admin/users", c.authed(c.users))
	mux.HandleFunc("POST /admin/users/{id}/{action}", c.authed(c.banUser))
	mux.HandleFunc("GET /admin/payouts", c.authed(c.payouts))
	mux.HandleFunc("POST /admin/payouts/settle", c.authed(c.settle))
	mux.HandleFunc("POST /admin/payouts/mark-paid", c.authed(c.markPaid))
}

// session is the authenticated admin.
type session struct {
	User *core.User
	CSRF string
	hash []byte
}

type ctxKey struct{}

// authed loads the session, enforces admin role and CSRF on POST, and sets
// no-store/frame headers.
func (c *Console) authed(h func(http.ResponseWriter, *http.Request, *session)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		setPageHeaders(w)
		sess, err := c.loadSession(r)
		if err != nil {
			c.Log.Error("admin session", "err", err)
			http.Error(w, "internal error", http.StatusInternalServerError)
			return
		}
		if sess == nil {
			if r.Method == http.MethodGet {
				http.Redirect(w, r, "/admin/login", http.StatusSeeOther)
				return
			}
			http.Error(w, "session expired, please sign in again", http.StatusUnauthorized)
			return
		}
		if r.Method == http.MethodPost {
			r.Body = http.MaxBytesReader(w, r.Body, 64<<10)
			if !c.sameOrigin(r) || !hmac.Equal([]byte(r.PostFormValue("csrf")), []byte(sess.CSRF)) {
				http.Error(w, "invalid CSRF token, reload the page and try again", http.StatusForbidden)
				return
			}
		}
		for _, v := range []string{r.PathValue("id"), r.PostFormValue("creator_id")} {
			if v != "" && !uuidPattern.MatchString(v) {
				c.back(w, r, "/admin", httpx.BadRequest("无效的 ID"), "")
				return
			}
		}
		h(w, r.WithContext(context.WithValue(r.Context(), ctxKey{}, sess)), sess)
	}
}

func setPageHeaders(w http.ResponseWriter) {
	h := w.Header()
	h.Set("Cache-Control", "no-store")
	h.Set("X-Frame-Options", "DENY")
	h.Set("Content-Security-Policy", "default-src 'self'; img-src * data:; media-src *; style-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'")
}

// sameOrigin rejects cross-site form posts when the browser sends Origin.
func (c *Console) sameOrigin(r *http.Request) bool {
	origin := r.Header.Get("Origin")
	if origin == "" || origin == "null" {
		return origin == ""
	}
	u, err := url.Parse(origin)
	if err != nil {
		return false
	}
	if u.Host == r.Host {
		return true
	}
	pub, err := url.Parse(c.Cfg.PublicBaseURL)
	return err == nil && u.Host == pub.Host
}

func (c *Console) loadSession(r *http.Request) (*session, error) {
	ck, err := r.Cookie(sessionCookie)
	if err != nil || ck.Value == "" {
		return nil, nil
	}
	hash := auth.HashToken(ck.Value)
	var csrf string
	var userID string
	err = c.DB.QueryRow(r.Context(), `SELECT s.csrf_token, s.user_id FROM admin_sessions s JOIN users u ON u.id = s.user_id
		WHERE s.token_hash = $1 AND s.expires_at > now() AND u.role = 'admin' AND u.banned_at IS NULL`, hash).Scan(&csrf, &userID)
	if core.IsNoRows(err) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	u, err := c.Svc.GetUser(r.Context(), c.DB, userID)
	if err != nil {
		return nil, err
	}
	return &session{User: u, CSRF: csrf, hash: hash}, nil
}

func (c *Console) setCookie(w http.ResponseWriter, name, value string, maxAge int, path string) {
	http.SetCookie(w, &http.Cookie{
		Name: name, Value: value, Path: path, MaxAge: maxAge, HttpOnly: true,
		Secure: c.Cfg.SecureCookies(), SameSite: http.SameSiteStrictMode,
	})
}

// pageData is passed to every template.
type pageData struct {
	Title   string
	Nav     string
	Session *session
	Flash   string
	Error   string
	Data    any
}

func (c *Console) render(w http.ResponseWriter, r *http.Request, page string, status int, d pageData) {
	if d.Flash == "" {
		d.Flash = r.URL.Query().Get("msg")
	}
	if d.Error == "" {
		d.Error = r.URL.Query().Get("err")
	}
	setPageHeaders(w)
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.WriteHeader(status)
	if err := c.pages[page].Execute(w, d); err != nil {
		c.Log.Error("render admin page", "page", page, "err", err)
	}
}

// back redirects to path with a flash message or an error.
func (c *Console) back(w http.ResponseWriter, r *http.Request, path string, err error, msg string) {
	q := url.Values{}
	if err != nil {
		var e *httpx.Error
		if errors.As(err, &e) {
			q.Set("err", e.Message)
		} else {
			c.Log.Error("admin action", "path", r.URL.Path, "err", err)
			q.Set("err", "操作失败: 内部错误")
		}
	} else if msg != "" {
		q.Set("msg", msg)
	}
	sep := "?"
	if strings.Contains(path, "?") {
		sep = "&"
	}
	http.Redirect(w, r, path+sep+q.Encode(), http.StatusSeeOther)
}

// ---- login ----

func (c *Console) loginPage(w http.ResponseWriter, r *http.Request) {
	token := auth.RandomToken(24)
	c.setCookie(w, loginCSRF, token, 3600, "/admin")
	c.render(w, r, "login", http.StatusOK, pageData{Title: "登录", Data: map[string]string{"CSRF": token}})
}

func (c *Console) login(w http.ResponseWriter, r *http.Request) {
	r.Body = http.MaxBytesReader(w, r.Body, 16<<10)
	fail := func(msg string, status int) {
		token := auth.RandomToken(24)
		c.setCookie(w, loginCSRF, token, 3600, "/admin")
		c.render(w, r, "login", status, pageData{Title: "登录", Error: msg, Data: map[string]string{"CSRF": token}})
	}
	ck, err := r.Cookie(loginCSRF)
	if err != nil || !c.sameOrigin(r) || !hmac.Equal([]byte(ck.Value), []byte(r.PostFormValue("csrf"))) {
		fail("页面已过期，请重试", http.StatusForbidden)
		return
	}
	ip := httpx.ClientIP(r, c.Cfg.TrustProxyHeaders)
	if !c.Limiter.Allow("admin-login:"+ip, 10, 10*time.Minute) {
		fail("尝试次数过多，请稍后再试", http.StatusTooManyRequests)
		return
	}
	email := strings.ToLower(strings.TrimSpace(r.PostFormValue("email")))
	u, err := core.ScanUser(c.DB.QueryRow(r.Context(), `SELECT `+core.UserColumns+` FROM users WHERE email = $1`, email))
	if err != nil && !core.IsNoRows(err) {
		c.Log.Error("admin login", "err", err)
		fail("内部错误", http.StatusInternalServerError)
		return
	}
	hash := ""
	if u != nil && u.PasswordHash != nil {
		hash = *u.PasswordHash
	}
	if !auth.CheckPassword(hash, r.PostFormValue("password")) {
		fail("邮箱或密码错误", http.StatusUnauthorized)
		return
	}
	if u.Role != "admin" && c.Cfg.IsAdminEmail(email) {
		if _, err := c.DB.Exec(r.Context(), `UPDATE users SET role = 'admin' WHERE id = $1`, u.ID); err == nil {
			u.Role = "admin"
		}
	}
	if u.Role != "admin" || u.BannedAt != nil {
		fail("该账号没有管理员权限", http.StatusForbidden)
		return
	}
	token := auth.RandomToken(32)
	if _, err := c.DB.Exec(r.Context(), `INSERT INTO admin_sessions (token_hash, user_id, csrf_token, expires_at)
		VALUES ($1, $2, $3, $4)`, auth.HashToken(token), u.ID, auth.RandomToken(24), time.Now().Add(sessionTTL)); err != nil {
		c.Log.Error("admin session create", "err", err)
		fail("内部错误", http.StatusInternalServerError)
		return
	}
	// Opportunistic cleanup of expired sessions.
	_, _ = c.DB.Exec(r.Context(), `DELETE FROM admin_sessions WHERE expires_at < now()`)
	c.setCookie(w, loginCSRF, "", -1, "/admin")
	c.setCookie(w, sessionCookie, token, int(sessionTTL.Seconds()), "/admin")
	http.Redirect(w, r, "/admin", http.StatusSeeOther)
}

func (c *Console) logout(w http.ResponseWriter, r *http.Request, s *session) {
	_, _ = c.DB.Exec(r.Context(), `DELETE FROM admin_sessions WHERE token_hash = $1`, s.hash)
	c.setCookie(w, sessionCookie, "", -1, "/admin")
	http.Redirect(w, r, "/admin/login", http.StatusSeeOther)
}

// ---- pages ----

func (c *Console) dashboard(w http.ResponseWriter, r *http.Request, s *session) {
	d, err := c.Svc.LoadDashboard(r.Context())
	if err != nil {
		c.fail(w, r, err)
		return
	}
	c.render(w, r, "dashboard", http.StatusOK, pageData{Title: "概览", Nav: "dashboard", Session: s, Data: d})
}

func (c *Console) fail(w http.ResponseWriter, r *http.Request, err error) {
	c.Log.Error("admin console", "path", r.URL.Path, "err", err)
	http.Error(w, "internal error", http.StatusInternalServerError)
}

const pageSize = 30

func pageNum(r *http.Request) int {
	n, err := strconv.Atoi(r.URL.Query().Get("page"))
	if err != nil || n < 1 {
		return 1
	}
	return min(n, 1000)
}

func (c *Console) review(w http.ResponseWriter, r *http.Request, s *session) {
	status := r.URL.Query().Get("status")
	if _, ok := statusLabels[status]; !ok || status == "open" || status == "resolved" {
		status = "pending"
	}
	page := pageNum(r)
	viewer := &core.Viewer{ID: s.User.ID, Admin: true}
	var q core.Query
	dir := "DESC"
	if status == "pending" {
		dir = "ASC"
	}
	sql := core.WallpaperSelect(&q, viewer, "") + ` WHERE w.deleted_at IS NULL AND w.status = ` + q.Arg(status) +
		` ORDER BY w.created_at ` + dir + `, w.id LIMIT ` + strconv.Itoa(pageSize+1) + ` OFFSET ` + strconv.Itoa((page-1)*pageSize)
	rows, err := c.DB.Query(r.Context(), sql, q.Args()...)
	if err != nil {
		c.fail(w, r, err)
		return
	}
	items, err := c.Svc.ScanWallpapers(r.Context(), rows, viewer)
	if err != nil {
		c.fail(w, r, err)
		return
	}
	more := len(items) > pageSize
	if more {
		items = items[:pageSize]
	}
	c.render(w, r, "review", http.StatusOK, pageData{Title: "内容审核", Nav: "review", Session: s, Data: map[string]any{
		"Status": status, "Items": items, "Page": page, "More": more, "Statuses": []string{"pending", "approved", "rejected", "removed"},
	}})
}

func (c *Console) moderate(w http.ResponseWriter, r *http.Request, _ *session) {
	id, action := r.PathValue("id"), r.PathValue("action")
	ret := r.PostFormValue("return")
	if !strings.HasPrefix(ret, "/admin/") || strings.HasPrefix(ret, "//") {
		ret = "/admin/review"
	}
	err := c.Svc.Moderate(r.Context(), id, action, r.PostFormValue("reason"))
	msg := map[string]string{"approve": "已通过", "reject": "已驳回", "remove": "已下架"}[action]
	c.back(w, r, ret, err, msg)
}

func (c *Console) reports(w http.ResponseWriter, r *http.Request, s *session) {
	status := r.URL.Query().Get("status")
	if status != "resolved" {
		status = "open"
	}
	rows, err := c.DB.Query(r.Context(), `SELECT `+core.ReportColumns+` FROM reports WHERE status = $1
		ORDER BY created_at `+map[string]string{"open": "ASC", "resolved": "DESC"}[status]+` LIMIT 100`, status)
	if err != nil {
		c.fail(w, r, err)
		return
	}
	items, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (core.Report, error) { return core.ScanReport(row) })
	if err != nil {
		c.fail(w, r, err)
		return
	}
	c.render(w, r, "reports", http.StatusOK, pageData{Title: "举报处理", Nav: "reports", Session: s,
		Data: map[string]any{"Status": status, "Items": items}})
}

func (c *Console) resolveReport(w http.ResponseWriter, r *http.Request, s *session) {
	err := c.Svc.ResolveReport(r.Context(), r.PathValue("id"), s.User.ID)
	c.back(w, r, "/admin/reports", err, "已标记为处理")
}

func (c *Console) categories(w http.ResponseWriter, r *http.Request, s *session) {
	items, err := c.Svc.ListCategories(r.Context())
	if err != nil {
		c.fail(w, r, err)
		return
	}
	c.render(w, r, "categories", http.StatusOK, pageData{Title: "分类管理", Nav: "categories", Session: s, Data: items})
}

func categoryForm(r *http.Request) core.CategoryInput {
	slug := strings.TrimSpace(r.PostFormValue("slug"))
	name := r.PostFormValue("name")
	cover := strings.TrimSpace(r.PostFormValue("cover_url"))
	in := core.CategoryInput{Slug: &slug, Name: &name, CoverURL: &cover}
	if n, err := strconv.Atoi(r.PostFormValue("sort")); err == nil {
		in.Sort = &n
	}
	return in
}

func (c *Console) createCategory(w http.ResponseWriter, r *http.Request, _ *session) {
	_, err := c.Svc.CreateCategory(r.Context(), categoryForm(r))
	c.back(w, r, "/admin/categories", err, "分类已创建")
}

func (c *Console) updateCategory(w http.ResponseWriter, r *http.Request, _ *session) {
	_, err := c.Svc.UpdateCategory(r.Context(), r.PathValue("id"), categoryForm(r))
	c.back(w, r, "/admin/categories", err, "分类已保存")
}

func (c *Console) deleteCategory(w http.ResponseWriter, r *http.Request, _ *session) {
	err := c.Svc.DeleteCategory(r.Context(), r.PathValue("id"))
	c.back(w, r, "/admin/categories", err, "分类已删除")
}

type userRow struct {
	ID, DisplayName, Role string
	Email, Phone          *string
	HasApple              bool
	BannedAt, MemberUntil *time.Time
	CreatedAt             time.Time
	Wallpapers            int64
}

func (c *Console) users(w http.ResponseWriter, r *http.Request, s *session) {
	q := strings.TrimSpace(r.URL.Query().Get("q"))
	pattern := "%" + strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`).Replace(q) + "%"
	rows, err := c.DB.Query(r.Context(), `SELECT u.id, u.display_name, u.role, u.email, u.phone, u.apple_sub IS NOT NULL,
		u.banned_at, u.membership_expires_at, u.created_at,
		(SELECT count(*) FROM wallpapers w WHERE w.creator_id = u.id)
		FROM users u
		WHERE $1 = '' OR u.display_name ILIKE $2 OR u.email ILIKE $2 OR u.phone ILIKE $2 OR u.id::text = $1
		ORDER BY u.created_at DESC LIMIT 100`, q, pattern)
	if err != nil {
		c.fail(w, r, err)
		return
	}
	items, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (userRow, error) {
		var u userRow
		return u, row.Scan(&u.ID, &u.DisplayName, &u.Role, &u.Email, &u.Phone, &u.HasApple, &u.BannedAt,
			&u.MemberUntil, &u.CreatedAt, &u.Wallpapers)
	})
	if err != nil {
		c.fail(w, r, err)
		return
	}
	c.render(w, r, "users", http.StatusOK, pageData{Title: "用户管理", Nav: "users", Session: s,
		Data: map[string]any{"Query": q, "Items": items}})
}

func (c *Console) banUser(w http.ResponseWriter, r *http.Request, _ *session) {
	action := r.PathValue("action")
	if action != "ban" && action != "unban" {
		http.NotFound(w, r)
		return
	}
	err := c.Svc.SetBanned(r.Context(), r.PathValue("id"), action == "ban", r.PostFormValue("reason"))
	c.back(w, r, "/admin/users?q="+url.QueryEscape(r.PostFormValue("q")), err,
		map[string]string{"ban": "已封禁", "unban": "已解封"}[action])
}

type settlementRow struct {
	Month                                                  string
	GrossCents, StoreFeeCents, PlatformFeeCents, PoolCents int64
	MemberDownloads                                        int64
	CreatedAt                                              time.Time
}

func (c *Console) payouts(w http.ResponseWriter, r *http.Request, s *session) {
	balances, err := c.Svc.CreatorBalances(r.Context(), 200)
	if err != nil {
		c.fail(w, r, err)
		return
	}
	rows, err := c.DB.Query(r.Context(), `SELECT month, gross_cents, store_fee_cents, platform_fee_cents, pool_cents,
		member_downloads, created_at FROM membership_pool_settlements ORDER BY month DESC LIMIT 24`)
	if err != nil {
		c.fail(w, r, err)
		return
	}
	settlements, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (settlementRow, error) {
		var st settlementRow
		return st, row.Scan(&st.Month, &st.GrossCents, &st.StoreFeeCents, &st.PlatformFeeCents, &st.PoolCents,
			&st.MemberDownloads, &st.CreatedAt)
	})
	if err != nil {
		c.fail(w, r, err)
		return
	}
	now := c.Svc.Now()
	lastMonth := time.Date(now.Year(), now.Month(), 1, 0, 0, 0, 0, time.UTC).AddDate(0, -1, 0).Format("2006-01")
	c.render(w, r, "payouts", http.StatusOK, pageData{Title: "收益结算", Nav: "payouts", Session: s, Data: map[string]any{
		"Balances": balances, "Settlements": settlements, "LastMonth": lastMonth,
		"StoreFee": c.Cfg.StoreFeePercent, "PlatformFee": c.Cfg.PlatformFeePercent,
	}})
}

func (c *Console) settle(w http.ResponseWriter, r *http.Request, s *session) {
	res, err := c.Svc.SettleMembershipPool(r.Context(), strings.TrimSpace(r.PostFormValue("month")), s.User.ID)
	msg := ""
	if err == nil {
		msg = fmt.Sprintf("%s 会员分成池已结算：%d 位创作者", res.Month, len(res.Shares))
		if res.AlreadySettled {
			msg = res.Month + " 之前已结算，未重复结算"
		}
	}
	c.back(w, r, "/admin/payouts", err, msg)
}

func (c *Console) markPaid(w http.ResponseWriter, r *http.Request, s *session) {
	p, err := c.Svc.MarkPaid(r.Context(), r.PostFormValue("creator_id"), s.User.ID)
	msg := ""
	if err == nil {
		msg = fmt.Sprintf("已记录打款 ¥%d.%02d", p.AmountCents/100, p.AmountCents%100)
	}
	c.back(w, r, "/admin/payouts", err, msg)
}
