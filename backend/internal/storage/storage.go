// Package storage abstracts object storage. Two drivers exist: "local" (files
// on disk, served by the API through HMAC-signed URLs) and "s3" (any
// S3-compatible service through presigned URLs).
package storage

import (
	"context"
	"errors"
	"io"
	"regexp"
	"strings"
	"time"
)

// ErrNotFound is returned by Stat when the object does not exist.
var ErrNotFound = errors.New("object not found")

// ObjectInfo describes a stored object.
type ObjectInfo struct {
	Size        int64
	ContentType string
}

// Store is an object store.
type Store interface {
	// PresignPut returns a URL the client PUTs the raw bytes to, plus the
	// headers it must send.
	PresignPut(ctx context.Context, key, contentType string, maxSize int64, ttl time.Duration) (url string, headers map[string]string, err error)
	// PresignGet returns a time-limited download URL.
	PresignGet(ctx context.Context, key string, ttl time.Duration) (string, error)
	// DisplayURL returns a URL for publicly visible images (thumbnails,
	// previews, avatars). It is stable for a while so clients can cache it.
	DisplayURL(ctx context.Context, key string) (string, error)
	// Put stores an object directly (used by the seed command and server-side jobs).
	Put(ctx context.Context, key string, r io.Reader, size int64, contentType string) error
	Stat(ctx context.Context, key string) (ObjectInfo, error)
	Delete(ctx context.Context, key string) error
}

var keyPattern = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9/_.-]{0,511}$`)

// ValidKey reports whether key is a safe object key (no traversal, no
// absolute paths, limited charset).
func ValidKey(key string) bool {
	if !keyPattern.MatchString(key) {
		return false
	}
	for _, part := range strings.Split(key, "/") {
		if part == "" || part == "." || part == ".." {
			return false
		}
	}
	return true
}

// ExtensionFor returns the file extension used for a content type.
func ExtensionFor(contentType string) string {
	switch contentType {
	case "image/jpeg":
		return ".jpg"
	case "image/png":
		return ".png"
	case "image/heic":
		return ".heic"
	case "image/webp":
		return ".webp"
	case "video/mp4":
		return ".mp4"
	case "video/quicktime":
		return ".mov"
	}
	return ""
}

// ContentTypeFor is the inverse of ExtensionFor.
func ContentTypeFor(key string) string {
	i := strings.LastIndexByte(key, '.')
	if i < 0 {
		return "application/octet-stream"
	}
	switch strings.ToLower(key[i:]) {
	case ".jpg", ".jpeg":
		return "image/jpeg"
	case ".png":
		return "image/png"
	case ".heic":
		return "image/heic"
	case ".webp":
		return "image/webp"
	case ".mp4":
		return "video/mp4"
	case ".mov":
		return "video/quicktime"
	}
	return "application/octet-stream"
}
