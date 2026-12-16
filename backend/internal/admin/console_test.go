package admin_test

import (
	"io"
	"net/http"
	"net/http/cookiejar"
	"net/url"
	"regexp"
	"strings"
	"testing"

	"github.com/tempforAI/wallpaper/backend/internal/testutil"
)

func TestMain(m *testing.M) { testutil.Main(m) }

var csrfRE = regexp.MustCompile(`name="csrf" value="([^"]+)"`)

type browser struct {
	t      *testing.T
	base   string
	client *http.Client
}

func newBrowser(t *testing.T, base string) *browser {
	jar, _ := cookiejar.New(nil)
	return &browser{t: t, base: base, client: &http.Client{Jar: jar, CheckRedirect: func(*http.Request, []*http.Request) error {
		return http.ErrUseLastResponse
	}}}
}

func (b *browser) do(method, path string, form url.Values, origin string) (int, string, http.Header) {
	b.t.Helper()
	var body io.Reader
	if form != nil {
		body = strings.NewReader(form.Encode())
	}
	req, _ := http.NewRequest(method, b.base+path, body)
	if form != nil {
		req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	}
	if origin != "" {
		req.Header.Set("Origin", origin)
	}
	resp, err := b.client.Do(req)
	if err != nil {
		b.t.Fatal(err)
	}
	defer resp.Body.Close()
	data, _ := io.ReadAll(resp.Body)
	return resp.StatusCode, string(data), resp.Header
}

func (b *browser) csrf(path string) string {
	b.t.Helper()
	status, page, _ := b.do("GET", path, nil, "")
	m := csrfRE.FindStringSubmatch(page)
	if status != 200 || m == nil {
		b.t.Fatalf("GET %s: %d, no csrf token: %.300s", path, status, page)
	}
	return m[1]
}

func (b *browser) login(email, password string) int {
	b.t.Helper()
	tok := b.csrf("/admin/login")
	status, _, _ := b.do("POST", "/admin/login", url.Values{"csrf": {tok}, "email": {email}, "password": {password}}, b.base)
	return status
}

func TestConsoleLoginAndModeration(t *testing.T) {
	e := testutil.NewEnv(t, nil)
	e.Admin("admin@example.com")
	creator := e.Register("creator@example.com", "Creator")
	e.Register("boss@example.com", "Boss") // listed in ADMIN_EMAILS
	id := e.Publish(creator.Token, map[string]any{"title": "待审核壁纸"})

	anon := newBrowser(t, e.Server.URL)
	if status, _, h := anon.do("GET", "/admin", nil, ""); status != http.StatusSeeOther || h.Get("Location") != "/admin/login" {
		t.Fatalf("anonymous dashboard: %d %v", status, h)
	}
	if st := anon.login("creator@example.com", "password123"); st != http.StatusForbidden {
		t.Fatalf("non-admin login: %d", st)
	}
	if st := anon.login("admin@example.com", "wrong-password"); st != http.StatusUnauthorized {
		t.Fatalf("wrong password: %d", st)
	}
	// Missing login CSRF.
	if st, _, _ := newBrowser(t, e.Server.URL).do("POST", "/admin/login", url.Values{"email": {"admin@example.com"}, "password": {"password123"}}, ""); st != http.StatusForbidden {
		t.Fatalf("login without csrf: %d", st)
	}

	b := newBrowser(t, e.Server.URL)
	if st := b.login("admin@example.com", "password123"); st != http.StatusSeeOther {
		t.Fatalf("admin login: %d", st)
	}
	for _, p := range []string{"/admin", "/admin/review", "/admin/reports", "/admin/categories", "/admin/users", "/admin/payouts"} {
		st, page, h := b.do("GET", p, nil, "")
		if st != 200 || !strings.Contains(page, "退出") || h.Get("Content-Security-Policy") == "" {
			t.Fatalf("GET %s: %d %.200s", p, st, page)
		}
	}
	_, review, _ := b.do("GET", "/admin/review", nil, "")
	if !strings.Contains(review, "待审核壁纸") {
		t.Fatal("pending wallpaper not listed on the review page")
	}
	tok := b.csrf("/admin/review")

	approve := "/admin/wallpapers/" + id + "/approve"
	if st, _, _ := b.do("POST", approve, url.Values{}, ""); st != http.StatusForbidden {
		t.Fatalf("approve without csrf: %d", st)
	}
	if st, _, _ := b.do("POST", approve, url.Values{"csrf": {tok}}, "https://evil.example"); st != http.StatusForbidden {
		t.Fatalf("cross-origin approve: %d", st)
	}
	if st, _, _ := b.do("POST", "/admin/wallpapers/not-a-uuid/approve", url.Values{"csrf": {tok}}, ""); st != http.StatusSeeOther {
		t.Fatalf("bad id: %d", st)
	}
	if st, _, h := b.do("POST", approve, url.Values{"csrf": {tok}, "return": {"//evil.example/"}}, e.Server.URL); st != http.StatusSeeOther || !strings.HasPrefix(h.Get("Location"), "/admin/review?") {
		t.Fatalf("approve: %d %v", st, h)
	}
	if s := testutil.Scalar[string](e, `SELECT status FROM wallpapers WHERE id = $1`, id); s != "approved" {
		t.Fatalf("status after approve: %s", s)
	}
	e.Must(200, "GET", "/v1/wallpapers/"+id, "", nil)

	// Category create via the console.
	if st, _, _ := b.do("POST", "/admin/categories", url.Values{"csrf": {tok}, "slug": {"retro"}, "name": {"复古"}, "sort": {"3"}}, ""); st != http.StatusSeeOther {
		t.Fatalf("create category: %d", st)
	}
	if n := testutil.Scalar[int](e, `SELECT count(*) FROM categories WHERE slug = 'retro'`); n != 1 {
		t.Fatalf("category not created")
	}

	// Ban via the console revokes API access.
	if st, _, _ := b.do("POST", "/admin/users/"+creator.ID+"/ban", url.Values{"csrf": {tok}, "reason": {"spam"}}, ""); st != http.StatusSeeOther {
		t.Fatalf("ban: %d", st)
	}
	e.Must(403, "GET", "/v1/me", creator.Token, nil)

	// Logout ends the session.
	if st, _, _ := b.do("POST", "/admin/logout", url.Values{"csrf": {tok}}, ""); st != http.StatusSeeOther {
		t.Fatalf("logout: %d", st)
	}
	if st, _, _ := b.do("GET", "/admin", nil, ""); st != http.StatusSeeOther {
		t.Fatalf("dashboard after logout: %d", st)
	}

	// An email listed in ADMIN_EMAILS is promoted on first console login.
	boss := newBrowser(t, e.Server.URL)
	if st := boss.login("boss@example.com", "password123"); st != http.StatusSeeOther {
		t.Fatalf("ADMIN_EMAILS login: %d", st)
	}
}
