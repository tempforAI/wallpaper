package storage

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

// Local stores objects on disk and serves them through HMAC-signed URLs
// handled by its own ServeHTTP (mounted at /files/).
type Local struct {
	dir     string
	baseURL string // e.g. http://localhost:8080/files
	secret  []byte
	now     func() time.Time
}

// NewLocal creates a local store rooted at dir. publicBaseURL is the API's
// public base URL; objects are served under {publicBaseURL}/files/{key}.
func NewLocal(dir, publicBaseURL string, secret []byte) (*Local, error) {
	abs, err := filepath.Abs(dir)
	if err != nil {
		return nil, err
	}
	if err := os.MkdirAll(abs, 0o750); err != nil {
		return nil, fmt.Errorf("create storage dir: %w", err)
	}
	mac := hmac.New(sha256.New, secret)
	mac.Write([]byte("local-storage-v1"))
	return &Local{
		dir:     abs,
		baseURL: strings.TrimRight(publicBaseURL, "/") + "/files",
		secret:  mac.Sum(nil),
		now:     time.Now,
	}, nil
}

func (l *Local) sign(method, key string, exp int64, extra string) string {
	mac := hmac.New(sha256.New, l.secret)
	fmt.Fprintf(mac, "%s\n%s\n%d\n%s", method, key, exp, extra)
	return hex.EncodeToString(mac.Sum(nil))
}

func (l *Local) objectURL(key string, q url.Values) string {
	return l.baseURL + "/" + (&url.URL{Path: key}).EscapedPath() + "?" + q.Encode()
}

func (l *Local) path(key string) (string, error) {
	if !ValidKey(key) {
		return "", errors.New("invalid key")
	}
	return filepath.Join(l.dir, filepath.FromSlash(key)), nil
}

// PresignPut implements Store.
func (l *Local) PresignPut(_ context.Context, key, contentType string, maxSize int64, ttl time.Duration) (string, map[string]string, error) {
	if !ValidKey(key) {
		return "", nil, errors.New("invalid key")
	}
	exp := l.now().Add(ttl).Unix()
	extra := contentType + "\n" + strconv.FormatInt(maxSize, 10)
	q := url.Values{
		"exp": {strconv.FormatInt(exp, 10)},
		"max": {strconv.FormatInt(maxSize, 10)},
		"sig": {l.sign(http.MethodPut, key, exp, extra)},
	}
	return l.objectURL(key, q), map[string]string{"Content-Type": contentType}, nil
}

// PresignGet implements Store.
func (l *Local) PresignGet(_ context.Context, key string, ttl time.Duration) (string, error) {
	if !ValidKey(key) {
		return "", errors.New("invalid key")
	}
	return l.getURL(key, l.now().Add(ttl).Unix()), nil
}

func (l *Local) getURL(key string, exp int64) string {
	q := url.Values{
		"exp": {strconv.FormatInt(exp, 10)},
		"sig": {l.sign(http.MethodGet, key, exp, "")},
	}
	return l.objectURL(key, q)
}

// DisplayURL implements Store. The expiry is aligned to a day boundary so
// the URL is identical for a whole day (client caches stay warm) and stays
// valid for at least 24 hours.
func (l *Local) DisplayURL(_ context.Context, key string) (string, error) {
	if !ValidKey(key) {
		return "", errors.New("invalid key")
	}
	const day = 24 * 60 * 60
	exp := (l.now().Unix()/day + 2) * day
	return l.getURL(key, exp), nil
}

// Put implements Store.
func (l *Local) Put(_ context.Context, key string, r io.Reader, size int64, _ string) error {
	p, err := l.path(key)
	if err != nil {
		return err
	}
	_, err = l.write(p, r, size)
	return err
}

func (l *Local) write(p string, r io.Reader, max int64) (int64, error) {
	if err := os.MkdirAll(filepath.Dir(p), 0o750); err != nil {
		return 0, err
	}
	tmp, err := os.CreateTemp(filepath.Dir(p), ".upload-*")
	if err != nil {
		return 0, err
	}
	defer os.Remove(tmp.Name()) //nolint:errcheck // no-op after rename
	n, err := io.Copy(tmp, io.LimitReader(r, max+1))
	if err == nil && n > max {
		err = errTooLarge
	}
	if cerr := tmp.Close(); err == nil {
		err = cerr
	}
	if err != nil {
		return n, err
	}
	return n, os.Rename(tmp.Name(), p)
}

var errTooLarge = errors.New("object too large")

// Stat implements Store.
func (l *Local) Stat(_ context.Context, key string) (ObjectInfo, error) {
	p, err := l.path(key)
	if err != nil {
		return ObjectInfo{}, ErrNotFound
	}
	fi, err := os.Stat(p)
	if errors.Is(err, fs.ErrNotExist) {
		return ObjectInfo{}, ErrNotFound
	}
	if err != nil {
		return ObjectInfo{}, err
	}
	return ObjectInfo{Size: fi.Size(), ContentType: ContentTypeFor(key)}, nil
}

// Delete implements Store.
func (l *Local) Delete(_ context.Context, key string) error {
	p, err := l.path(key)
	if err != nil {
		return err
	}
	if err := os.Remove(p); err != nil && !errors.Is(err, fs.ErrNotExist) {
		return err
	}
	return nil
}

// ServeHTTP serves signed GET/HEAD downloads and signed PUT uploads under
// /files/{key}.
func (l *Local) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	key := strings.TrimPrefix(r.URL.Path, "/files/")
	q := r.URL.Query()
	exp, err := strconv.ParseInt(q.Get("exp"), 10, 64)
	if err != nil || !ValidKey(key) {
		http.Error(w, "invalid URL", http.StatusForbidden)
		return
	}
	if l.now().Unix() > exp {
		http.Error(w, "URL expired", http.StatusForbidden)
		return
	}
	sig := q.Get("sig")
	switch r.Method {
	case http.MethodGet, http.MethodHead:
		if !hmac.Equal([]byte(sig), []byte(l.sign(http.MethodGet, key, exp, ""))) {
			http.Error(w, "invalid signature", http.StatusForbidden)
			return
		}
		p, _ := l.path(key)
		f, err := os.Open(p)
		if err != nil {
			http.Error(w, "not found", http.StatusNotFound)
			return
		}
		defer f.Close()
		fi, err := f.Stat()
		if err != nil || fi.IsDir() {
			http.Error(w, "not found", http.StatusNotFound)
			return
		}
		w.Header().Set("Content-Type", ContentTypeFor(key))
		w.Header().Set("Cache-Control", "private, max-age=86400")
		http.ServeContent(w, r, "", fi.ModTime(), f)
	case http.MethodPut:
		max, err := strconv.ParseInt(q.Get("max"), 10, 64)
		ct := r.Header.Get("Content-Type")
		if err != nil || !hmac.Equal([]byte(sig), []byte(l.sign(http.MethodPut, key, exp, ct+"\n"+q.Get("max")))) {
			http.Error(w, "invalid signature (Content-Type must match the presigned type)", http.StatusForbidden)
			return
		}
		if r.ContentLength > max {
			http.Error(w, "too large", http.StatusRequestEntityTooLarge)
			return
		}
		p, _ := l.path(key)
		if _, err := l.write(p, r.Body, max); err != nil {
			if errors.Is(err, errTooLarge) {
				http.Error(w, "too large", http.StatusRequestEntityTooLarge)
				return
			}
			http.Error(w, "upload failed", http.StatusInternalServerError)
			return
		}
		w.WriteHeader(http.StatusOK)
	default:
		w.Header().Set("Allow", "GET, HEAD, PUT")
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
	}
}
