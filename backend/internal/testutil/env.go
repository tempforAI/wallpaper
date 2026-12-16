package testutil

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/tempforAI/wallpaper/backend/internal/auth"
	"github.com/tempforAI/wallpaper/backend/internal/config"
	"github.com/tempforAI/wallpaper/backend/internal/db"
	"github.com/tempforAI/wallpaper/backend/internal/payments"
	"github.com/tempforAI/wallpaper/backend/internal/server"
	"github.com/tempforAI/wallpaper/backend/internal/sms"
	"github.com/tempforAI/wallpaper/backend/internal/storage"
)

// BundleID is the bundle id configured in test environments.
const BundleID = "com.tempforai.wallpaper.test"

// Env is a running test server with fakes for every external service.
type Env struct {
	T        testing.TB
	DB       *pgxpool.Pool
	Cfg      *config.Config
	App      *server.App
	Server   *httptest.Server
	SMS      *sms.Recorder
	Store    *storage.Local
	AppleCA  *AppleStoreCA
	AppleID  *AppleIDProvider
	Google   *FakeGoogle
	Client   *http.Client
	Settings map[string]string
}

// NewEnv starts a server on a fresh database. overrides replace env vars.
func NewEnv(t testing.TB, overrides map[string]string) *Env {
	t.Helper()
	url := DatabaseURL(t)
	e := &Env{T: t, SMS: &sms.Recorder{}, Google: &FakeGoogle{}, Client: &http.Client{
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}}
	var handler http.Handler
	e.Server = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { handler.ServeHTTP(w, r) }))
	t.Cleanup(e.Server.Close)

	e.Settings = map[string]string{
		"DATABASE_URL":      url,
		"PUBLIC_BASE_URL":   e.Server.URL,
		"JWT_SECRET":        "test-secret-test-secret-test-secret-0123456789",
		"STORAGE_DRIVER":    "local",
		"LOCAL_STORAGE_DIR": t.TempDir(),
		"APPLE_BUNDLE_IDS":  BundleID,
		"PAYMENTS_MOCK":     "true",
		"ADMIN_EMAILS":      "boss@example.com",
		"SMS_IP_HOURLY_CAP": "1000",
	}
	for k, v := range overrides {
		e.Settings[k] = v
	}
	cfg, err := config.LoadFrom(func(k string) string { return e.Settings[k] })
	if err != nil {
		t.Fatal(err)
	}
	e.Cfg = cfg
	log := DiscardLogger()
	e.DB, err = db.Open(context.Background(), url)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(e.DB.Close)
	e.Store, err = storage.NewLocal(cfg.LocalStorageDir, cfg.PublicBaseURL, cfg.JWTSecret)
	if err != nil {
		t.Fatal(err)
	}
	e.AppleCA = NewAppleStoreCA(t, true)
	e.AppleID = NewAppleIDProvider(t)
	appleID := auth.NewAppleIDVerifier(cfg.AppleBundleIDs)
	appleID.KeysURL = e.AppleID.Server.URL
	e.App, err = server.New(server.Deps{
		Config: cfg, DB: e.DB, Store: e.Store, SMS: e.SMS, Log: log,
		AppleID:    appleID,
		AppleStore: payments.NewAppleJWSVerifier(e.AppleCA.RootPool, cfg.AppleBundleIDs),
		Google:     e.Google,
	})
	if err != nil {
		t.Fatal(err)
	}
	handler = e.App.Handler
	return e
}

// Response is a decoded HTTP response.
type Response struct {
	Status int
	Header http.Header
	Body   []byte
}

// JSON decodes the body into v.
func (r *Response) JSON(t testing.TB, v any) {
	t.Helper()
	if err := json.Unmarshal(r.Body, v); err != nil {
		t.Fatalf("decode %s: %v", r.Body, err)
	}
}

// Map decodes the body as a JSON object.
func (r *Response) Map(t testing.TB) map[string]any {
	t.Helper()
	var m map[string]any
	r.JSON(t, &m)
	return m
}

// ErrorCode returns error.code from an error response.
func (r *Response) ErrorCode() string {
	var e struct {
		Error struct {
			Code string `json:"code"`
		} `json:"error"`
	}
	_ = json.Unmarshal(r.Body, &e)
	return e.Error.Code
}

// Do performs a request against the test server. body may be nil, a string
// (sent as-is) or any value (sent as JSON).
func (e *Env) Do(method, path, token string, body any) *Response {
	e.T.Helper()
	var rd io.Reader
	switch b := body.(type) {
	case nil:
	case string:
		rd = strings.NewReader(b)
	case []byte:
		rd = bytes.NewReader(b)
	default:
		buf, err := json.Marshal(b)
		if err != nil {
			e.T.Fatal(err)
		}
		rd = bytes.NewReader(buf)
	}
	u := path
	if !strings.HasPrefix(path, "http") {
		u = e.Server.URL + path
	}
	req, err := http.NewRequest(method, u, rd)
	if err != nil {
		e.T.Fatal(err)
	}
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	resp, err := e.Client.Do(req)
	if err != nil {
		e.T.Fatal(err)
	}
	defer resp.Body.Close()
	b, _ := io.ReadAll(resp.Body)
	return &Response{Status: resp.StatusCode, Header: resp.Header, Body: b}
}

// Must performs a request and fails the test unless the status matches.
func (e *Env) Must(want int, method, path, token string, body any) *Response {
	e.T.Helper()
	r := e.Do(method, path, token, body)
	if r.Status != want {
		e.T.Fatalf("%s %s: status %d, want %d: %s", method, path, r.Status, want, r.Body)
	}
	return r
}

// User is a registered test user.
type User struct {
	ID, Email, Token, Refresh string
}

// Register creates an email account and returns its tokens.
func (e *Env) Register(email, name string) *User {
	e.T.Helper()
	r := e.Must(http.StatusCreated, "POST", "/v1/auth/email/register", "", map[string]string{
		"email": email, "password": "password123", "display_name": name,
	})
	var out struct {
		AccessToken  string `json:"access_token"`
		RefreshToken string `json:"refresh_token"`
		User         struct {
			ID string `json:"id"`
		} `json:"user"`
	}
	r.JSON(e.T, &out)
	return &User{ID: out.User.ID, Email: email, Token: out.AccessToken, Refresh: out.RefreshToken}
}

// Admin registers a user and grants the admin role.
func (e *Env) Admin(email string) *User {
	e.T.Helper()
	u := e.Register(email, "Admin")
	e.Exec(`UPDATE users SET role = 'admin' WHERE id = $1`, u.ID)
	return u
}

// Exec runs SQL against the test database.
func (e *Env) Exec(sql string, args ...any) {
	e.T.Helper()
	if _, err := e.DB.Exec(context.Background(), sql, args...); err != nil {
		e.T.Fatalf("exec %q: %v", sql, err)
	}
}

// Scalar runs a single-value query.
func Scalar[T any](e *Env, sql string, args ...any) T {
	e.T.Helper()
	var v T
	if err := e.DB.QueryRow(context.Background(), sql, args...).Scan(&v); err != nil {
		e.T.Fatalf("query %q: %v", sql, err)
	}
	return v
}

// Upload presigns and PUTs bytes, returning the key.
func (e *Env) Upload(token, role, contentType string, data []byte) string {
	e.T.Helper()
	r := e.Must(http.StatusOK, "POST", "/v1/uploads", token, map[string]any{
		"filename": "f", "content_type": contentType, "size_bytes": len(data), "role": role,
	})
	var up struct {
		Key       string            `json:"key"`
		UploadURL string            `json:"upload_url"`
		Headers   map[string]string `json:"headers"`
	}
	r.JSON(e.T, &up)
	req, _ := http.NewRequest(http.MethodPut, up.UploadURL, bytes.NewReader(data))
	for k, v := range up.Headers {
		req.Header.Set(k, v)
	}
	resp, err := e.Client.Do(req)
	if err != nil {
		e.T.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		e.T.Fatalf("PUT upload: status %d", resp.StatusCode)
	}
	return up.Key
}

// Publish uploads assets and creates a wallpaper; returns its id.
func (e *Env) Publish(token string, body map[string]any) string {
	e.T.Helper()
	orig := e.Upload(token, "original", "image/png", []byte("fake-png-original"))
	thumb := e.Upload(token, "thumbnail", "image/jpeg", []byte("fake-jpeg-thumb"))
	req := map[string]any{
		"title": "Aurora", "kind": "static", "access": "free", "tags": []string{"ocean"},
		"assets": []map[string]any{
			{"role": "original", "key": orig, "content_type": "image/png", "width": 3840, "height": 2160, "size_bytes": 17},
			{"role": "thumbnail", "key": thumb, "content_type": "image/jpeg", "width": 540, "height": 960, "size_bytes": 15},
		},
	}
	for k, v := range body {
		req[k] = v
	}
	r := e.Must(http.StatusCreated, "POST", "/v1/wallpapers", token, req)
	return r.Map(e.T)["id"].(string)
}

// Approve approves a wallpaper directly in the database.
func (e *Env) Approve(id string) {
	e.T.Helper()
	e.Exec(`UPDATE wallpapers SET status = 'approved', approved_at = now() WHERE id = $1`, id)
}

// FakeGoogle is an in-memory GoogleVerifier.
type FakeGoogle struct {
	mu            sync.Mutex
	Products      map[string]*payments.Transaction // key: productID + "|" + token
	Subscriptions map[string]*payments.Transaction // key: token
}

// SetProduct registers a one-time purchase.
func (f *FakeGoogle) SetProduct(productID, token string, t *payments.Transaction) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.Products == nil {
		f.Products = map[string]*payments.Transaction{}
	}
	f.Products[productID+"|"+token] = t
}

// SetSubscription registers a subscription state.
func (f *FakeGoogle) SetSubscription(token string, t *payments.Transaction) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.Subscriptions == nil {
		f.Subscriptions = map[string]*payments.Transaction{}
	}
	f.Subscriptions[token] = t
}

// Product implements payments.GoogleVerifier.
func (f *FakeGoogle) Product(_ context.Context, productID, token string) (*payments.Transaction, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if t, ok := f.Products[productID+"|"+token]; ok {
		c := *t
		return &c, nil
	}
	return nil, fmt.Errorf("%w: unknown token", payments.ErrInvalid)
}

// Subscription implements payments.GoogleVerifier.
func (f *FakeGoogle) Subscription(_ context.Context, token string) (*payments.Transaction, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if t, ok := f.Subscriptions[token]; ok {
		c := *t
		return &c, nil
	}
	return nil, fmt.Errorf("%w: unknown token", payments.ErrInvalid)
}
