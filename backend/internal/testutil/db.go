// Package testutil provides integration-test helpers: isolated PostgreSQL
// databases, a fully wired test server and fake stores.
package testutil

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"fmt"
	"io"
	"log/slog"
	"net/url"
	"os"
	"sync"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/tempforAI/wallpaper/backend/internal/auth"
	"github.com/tempforAI/wallpaper/backend/internal/db"
)

func init() { auth.BcryptCost = 4 } // bcrypt.MinCost keeps tests fast

var (
	tplOnce sync.Once
	tplName string
	tplErr  error
)

// Main runs the package tests and drops the package's template database.
// Call it from TestMain.
func Main(m *testing.M) {
	code := m.Run()
	if tplName != "" {
		ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
		if conn, err := connectAdmin(ctx, os.Getenv("TEST_DATABASE_URL")); err == nil {
			_, _ = conn.Exec(ctx, `DROP DATABASE IF EXISTS `+pgx.Identifier{tplName}.Sanitize()+` WITH (FORCE)`)
			conn.Close(ctx)
		}
		cancel()
	}
	os.Exit(code)
}

// DiscardLogger returns a logger that drops everything (set TEST_LOG=1 to see logs).
func DiscardLogger() *slog.Logger {
	if os.Getenv("TEST_LOG") != "" {
		return slog.New(slog.NewTextHandler(os.Stderr, &slog.HandlerOptions{Level: slog.LevelDebug}))
	}
	return slog.New(slog.NewTextHandler(io.Discard, nil))
}

func randomName(prefix string) string {
	b := make([]byte, 6)
	_, _ = rand.Read(b)
	return prefix + hex.EncodeToString(b)
}

// connectAdmin connects to TEST_DATABASE_URL, falling back to the
// "postgres" maintenance database when the named database does not exist.
func connectAdmin(ctx context.Context, base string) (*pgx.Conn, error) {
	conn, err := pgx.Connect(ctx, base)
	if err == nil {
		return conn, nil
	}
	if alt, aerr := withDatabase(base, "postgres"); aerr == nil {
		if c, cerr := pgx.Connect(ctx, alt); cerr == nil {
			return c, nil
		}
	}
	return nil, err
}

func withDatabase(base, name string) (string, error) {
	u, err := url.Parse(base)
	if err != nil {
		return "", err
	}
	u.Path = "/" + name
	return u.String(), nil
}

// DatabaseURL returns the URL of a fresh, migrated, isolated database that is
// dropped when the test ends. The test is skipped when TEST_DATABASE_URL is
// not set.
func DatabaseURL(t testing.TB) string {
	t.Helper()
	base := os.Getenv("TEST_DATABASE_URL")
	if base == "" {
		t.Skip("TEST_DATABASE_URL is not set; skipping integration test " +
			"(example: TEST_DATABASE_URL=postgres://postgres@127.0.0.1:5432/wallpaper_test?sslmode=disable)")
	}
	ctx := context.Background()
	tplOnce.Do(func() { tplName, tplErr = createTemplate(ctx, base) })
	if tplErr != nil {
		t.Fatalf("create template database: %v", tplErr)
	}
	name := randomName("wp_test_")
	conn, err := connectAdmin(ctx, base)
	if err != nil {
		t.Fatalf("connect: %v", err)
	}
	defer conn.Close(ctx)
	// CREATE DATABASE ... TEMPLATE fails if another session is using the
	// template at the same moment; retry briefly.
	for i := 0; ; i++ {
		_, err = conn.Exec(ctx, `CREATE DATABASE `+pgx.Identifier{name}.Sanitize()+` TEMPLATE `+pgx.Identifier{tplName}.Sanitize())
		if err == nil || i == 20 {
			break
		}
		time.Sleep(100 * time.Millisecond)
	}
	if err != nil {
		t.Fatalf("create test database: %v", err)
	}
	t.Cleanup(func() {
		ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
		defer cancel()
		if c, err := connectAdmin(ctx, base); err == nil {
			_, _ = c.Exec(ctx, `DROP DATABASE IF EXISTS `+pgx.Identifier{name}.Sanitize()+` WITH (FORCE)`)
			c.Close(ctx)
		}
	})
	u, err := withDatabase(base, name)
	if err != nil {
		t.Fatal(err)
	}
	return u
}

func createTemplate(ctx context.Context, base string) (string, error) {
	name := randomName("wp_tpl_")
	conn, err := connectAdmin(ctx, base)
	if err != nil {
		return "", err
	}
	defer conn.Close(ctx)
	if _, err := conn.Exec(ctx, `CREATE DATABASE `+pgx.Identifier{name}.Sanitize()); err != nil {
		return "", err
	}
	u, err := withDatabase(base, name)
	if err != nil {
		return "", err
	}
	pool, err := db.Open(ctx, u)
	if err != nil {
		return "", err
	}
	defer pool.Close()
	if err := db.Migrate(ctx, pool, nil); err != nil {
		return "", fmt.Errorf("migrate template: %w", err)
	}
	return name, nil
}

// NewDB returns a pool on a fresh isolated database.
func NewDB(t testing.TB) *pgxpool.Pool {
	t.Helper()
	pool, err := db.Open(context.Background(), DatabaseURL(t))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)
	return pool
}
