package storage

import (
	"context"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"
)

func TestLocalSignedURLs(t *testing.T) {
	l, err := NewLocal(t.TempDir(), "http://example.test", []byte("secret"))
	if err != nil {
		t.Fatal(err)
	}
	ctx := context.Background()
	key := "uploads/u1/original/abc.png"
	put, hdr, err := l.PresignPut(ctx, key, "image/png", 10, time.Minute)
	if err != nil {
		t.Fatal(err)
	}
	do := func(method, raw, ct, body string) int {
		u, _ := url.Parse(raw)
		req := httptest.NewRequest(method, u.RequestURI(), strings.NewReader(body))
		if ct != "" {
			req.Header.Set("Content-Type", ct)
		}
		rec := httptest.NewRecorder()
		l.ServeHTTP(rec, req)
		return rec.Code
	}
	if c := do("PUT", put, "text/html", "hello"); c != http.StatusForbidden {
		t.Fatalf("content-type mismatch: %d", c)
	}
	if c := do("PUT", put, hdr["Content-Type"], "this is too large"); c != http.StatusRequestEntityTooLarge {
		t.Fatalf("oversize: %d", c)
	}
	if c := do("PUT", strings.Replace(put, "max=10", "max=1000", 1), hdr["Content-Type"], "hello"); c != http.StatusForbidden {
		t.Fatalf("tampered max: %d", c)
	}
	if c := do("PUT", put, hdr["Content-Type"], "hello"); c != http.StatusOK {
		t.Fatalf("put: %d", c)
	}
	if info, err := l.Stat(ctx, key); err != nil || info.Size != 5 {
		t.Fatalf("stat: %+v %v", info, err)
	}
	get, _ := l.PresignGet(ctx, key, time.Minute)
	if c := do("GET", get, "", ""); c != http.StatusOK {
		t.Fatalf("get: %d", c)
	}
	if c := do("GET", strings.Replace(get, "abc.png", "abd.png", 1), "", ""); c != http.StatusForbidden {
		t.Fatalf("other key with same signature: %d", c)
	}
	if c := do("PUT", get, "image/png", "x"); c != http.StatusForbidden {
		t.Fatalf("GET signature used for PUT: %d", c)
	}
	l.now = func() time.Time { return time.Now().Add(2 * time.Minute) }
	if c := do("GET", get, "", ""); c != http.StatusForbidden {
		t.Fatalf("expired: %d", c)
	}
	for _, bad := range []string{"../etc/passwd", "a//b.png", "a/./b.png", "/abs.png", "a/../../b.png"} {
		if ValidKey(bad) {
			t.Errorf("ValidKey(%q) = true", bad)
		}
		if _, _, err := l.PresignPut(ctx, bad, "image/png", 1, time.Minute); err == nil {
			t.Errorf("presign accepted %q", bad)
		}
	}
}
