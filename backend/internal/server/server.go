// Package server wires configuration, dependencies and HTTP routes together.
package server

import (
	"context"
	"fmt"
	"log/slog"
	"net/http"
	"path/filepath"

	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/tempforAI/wallpaper/backend/internal/admin"
	"github.com/tempforAI/wallpaper/backend/internal/api"
	"github.com/tempforAI/wallpaper/backend/internal/auth"
	"github.com/tempforAI/wallpaper/backend/internal/config"
	"github.com/tempforAI/wallpaper/backend/internal/core"
	"github.com/tempforAI/wallpaper/backend/internal/db"
	"github.com/tempforAI/wallpaper/backend/internal/httpx"
	"github.com/tempforAI/wallpaper/backend/internal/payments"
	"github.com/tempforAI/wallpaper/backend/internal/sms"
	"github.com/tempforAI/wallpaper/backend/internal/storage"
)

// Deps are the pluggable dependencies of the HTTP handler.
type Deps struct {
	Config     *config.Config
	DB         *pgxpool.Pool
	Store      storage.Store
	SMS        sms.Provider
	AppleID    api.AppleIDVerifier
	AppleStore payments.AppleVerifier
	Google     payments.GoogleVerifier
	Log        *slog.Logger
}

// App is a built application.
type App struct {
	Handler http.Handler
	Service *core.Service
	API     *api.Server
}

// New builds the HTTP handler from explicit dependencies (used by tests and
// by Build).
func New(d Deps) (*App, error) {
	svc := core.NewService(d.DB, d.Store, d.Config, d.Log)
	limiter := httpx.NewRateLimiter()
	a := &api.Server{
		Svc: svc, DB: d.DB, Cfg: d.Config, Store: d.Store,
		Tokens:  &auth.Tokens{Secret: d.Config.JWTSecret, TTL: d.Config.AccessTokenTTL, Issuer: "wallpaper"},
		SMS:     d.SMS,
		AppleID: d.AppleID, AppleStore: d.AppleStore, Google: d.Google,
		Limiter: limiter, Log: d.Log,
	}
	console, err := admin.New(svc, limiter)
	if err != nil {
		return nil, err
	}
	mux := http.NewServeMux()
	a.Routes(mux)
	console.Routes(mux)
	if h, ok := d.Store.(http.Handler); ok {
		mux.Handle("/files/", h)
	}
	mux.HandleFunc("GET /{$}", func(w http.ResponseWriter, r *http.Request) {
		httpx.WriteJSON(w, http.StatusOK, map[string]string{"service": "wallpaper-api", "docs": "/v1"})
	})

	var h http.Handler = mux
	h = httpx.CORS(d.Config.CORSAllowedOrigins)(h)
	h = httpx.SecurityHeaders(h)
	h = httpx.RequestContext(d.Log, d.Config.TrustProxyHeaders)(h)
	return &App{Handler: h, Service: svc, API: a}, nil
}

// Build creates all production dependencies from the configuration:
// database (with migrations), storage, SMS, Apple and Google verifiers.
func Build(ctx context.Context, cfg *config.Config, log *slog.Logger) (*App, *pgxpool.Pool, error) {
	pool, err := db.Open(ctx, cfg.DatabaseURL)
	if err != nil {
		return nil, nil, err
	}
	fail := func(err error) (*App, *pgxpool.Pool, error) {
		pool.Close()
		return nil, nil, err
	}
	if err := db.Migrate(ctx, pool, log); err != nil {
		return fail(err)
	}
	store, err := NewStore(ctx, cfg)
	if err != nil {
		return fail(err)
	}
	smsProvider, err := sms.New(cfg, log)
	if err != nil {
		return fail(err)
	}
	deps := Deps{
		Config: cfg, DB: pool, Store: store, SMS: smsProvider, Log: log,
		AppleID:    auth.NewAppleIDVerifier(cfg.AppleBundleIDs),
		AppleStore: payments.Unconfigured{},
		Google:     payments.Unconfigured{},
	}
	if len(cfg.AppleBundleIDs) > 0 {
		cacheDir := filepath.Join(cfg.LocalStorageDir, ".cache")
		deps.AppleStore = payments.NewAppleJWSVerifierFromConfig(ctx, cfg.AppleRootCAPath, cacheDir, cfg.AppleBundleIDs, log)
	} else {
		log.Warn("APPLE_BUNDLE_IDS is empty: Sign in with Apple and App Store purchases are disabled")
	}
	if cfg.GooglePackageName != "" && cfg.GoogleServiceAccountJSON != "" {
		g, err := payments.NewGooglePlay(ctx, cfg.GooglePackageName, cfg.GoogleServiceAccountJSON)
		if err != nil {
			return fail(err)
		}
		deps.Google = g
	} else {
		log.Warn("GOOGLE_PACKAGE_NAME / GOOGLE_SERVICE_ACCOUNT_JSON not set: Google Play purchases are disabled")
	}
	if err := EnsureBootstrapAdmin(ctx, pool, cfg, log); err != nil {
		return fail(err)
	}
	app, err := New(deps)
	if err != nil {
		return fail(err)
	}
	return app, pool, nil
}

// NewStore creates the configured storage driver.
func NewStore(ctx context.Context, cfg *config.Config) (storage.Store, error) {
	switch cfg.StorageDriver {
	case "s3":
		return storage.NewS3(ctx, storage.S3Options{
			Endpoint: cfg.S3.Endpoint, PresignEndpoint: cfg.S3.PresignEndpoint, Region: cfg.S3.Region,
			Bucket: cfg.S3.Bucket, AccessKey: cfg.S3.AccessKey, SecretKey: cfg.S3.SecretKey,
			UseSSL: cfg.S3.UseSSL, PathStyle: cfg.S3.PathStyle, PublicBaseURL: cfg.S3.PublicBaseURL,
		})
	case "local":
		return storage.NewLocal(cfg.LocalStorageDir, cfg.PublicBaseURL, cfg.JWTSecret)
	}
	return nil, fmt.Errorf("unknown storage driver %q", cfg.StorageDriver)
}

// EnsureBootstrapAdmin creates the ADMIN_BOOTSTRAP_EMAIL account with
// ADMIN_BOOTSTRAP_PASSWORD if it does not exist, and makes sure it is an
// admin. An existing password is never overwritten.
func EnsureBootstrapAdmin(ctx context.Context, pool *pgxpool.Pool, cfg *config.Config, log *slog.Logger) error {
	if cfg.AdminBootstrapEmail == "" || cfg.AdminBootstrapPassword == "" {
		return nil
	}
	if len(cfg.AdminBootstrapPassword) < 8 {
		return fmt.Errorf("ADMIN_BOOTSTRAP_PASSWORD must be at least 8 characters")
	}
	hash, err := auth.HashPassword(cfg.AdminBootstrapPassword)
	if err != nil {
		return err
	}
	tag, err := pool.Exec(ctx, `INSERT INTO users (email, password_hash, display_name, role)
		VALUES ($1, $2, '管理员', 'admin')
		ON CONFLICT (email) DO UPDATE SET role = 'admin', banned_at = NULL
		WHERE users.role <> 'admin' OR users.banned_at IS NOT NULL`, cfg.AdminBootstrapEmail, hash)
	if err != nil {
		return fmt.Errorf("bootstrap admin: %w", err)
	}
	if tag.RowsAffected() > 0 {
		log.Info("bootstrap admin ensured", "email", cfg.AdminBootstrapEmail)
	}
	return nil
}
