package storage

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"

	"github.com/minio/minio-go/v7"
	"github.com/minio/minio-go/v7/pkg/credentials"
)

// S3Options configures the S3 driver. Works with AWS S3, MinIO, Aliyun OSS
// (S3-compatible endpoint), Cloudflare R2 and others.
type S3Options struct {
	Endpoint string // host[:port], or a URL with scheme
	// PresignEndpoint is the endpoint clients reach (used only to sign URLs);
	// defaults to Endpoint. Useful when the API talks to MinIO over a private
	// network name such as http://minio:9000.
	PresignEndpoint string
	Region          string
	Bucket          string
	AccessKey       string
	SecretKey       string
	UseSSL          bool
	PathStyle       bool
	PublicBaseURL   string // optional public/CDN base for display images
}

// S3 is the S3-compatible driver.
type S3 struct {
	client  *minio.Client
	presign *minio.Client
	bucket  string
	public  string
}

// NewS3 creates the driver and makes sure the bucket exists.
func NewS3(ctx context.Context, o S3Options) (*S3, error) {
	newClient := func(raw string) (*minio.Client, error) {
		endpoint, secure := raw, o.UseSSL
		if u, err := url.Parse(raw); err == nil && u.Host != "" {
			endpoint, secure = u.Host, u.Scheme == "https"
		}
		lookup := minio.BucketLookupAuto
		if o.PathStyle {
			lookup = minio.BucketLookupPath
		}
		return minio.New(endpoint, &minio.Options{
			Creds:        credentials.NewStaticV4(o.AccessKey, o.SecretKey, ""),
			Secure:       secure,
			Region:       o.Region, // explicit region: presigning needs no network call
			BucketLookup: lookup,
		})
	}
	client, err := newClient(o.Endpoint)
	if err != nil {
		return nil, fmt.Errorf("s3 client: %w", err)
	}
	presign := client
	if o.PresignEndpoint != "" && o.PresignEndpoint != o.Endpoint {
		if presign, err = newClient(o.PresignEndpoint); err != nil {
			return nil, fmt.Errorf("s3 presign client: %w", err)
		}
	}
	ok, err := client.BucketExists(ctx, o.Bucket)
	if err != nil {
		return nil, fmt.Errorf("s3 bucket check: %w", err)
	}
	if !ok {
		if err := client.MakeBucket(ctx, o.Bucket, minio.MakeBucketOptions{Region: o.Region}); err != nil {
			return nil, fmt.Errorf("s3 create bucket: %w", err)
		}
	}
	return &S3{client: client, presign: presign, bucket: o.Bucket, public: strings.TrimRight(o.PublicBaseURL, "/")}, nil
}

// PresignPut implements Store. The Content-Type header is part of the
// signature, so the client must send exactly that type.
func (s *S3) PresignPut(ctx context.Context, key, contentType string, _ int64, ttl time.Duration) (string, map[string]string, error) {
	h := http.Header{}
	h.Set("Content-Type", contentType)
	u, err := s.presign.PresignHeader(ctx, http.MethodPut, s.bucket, key, ttl, nil, h)
	if err != nil {
		return "", nil, err
	}
	return u.String(), map[string]string{"Content-Type": contentType}, nil
}

// PresignGet implements Store.
func (s *S3) PresignGet(ctx context.Context, key string, ttl time.Duration) (string, error) {
	u, err := s.presign.PresignedGetObject(ctx, s.bucket, key, ttl, nil)
	if err != nil {
		return "", err
	}
	return u.String(), nil
}

// DisplayURL implements Store: the public base URL when configured (make
// the display prefixes readable there), otherwise a 24 h presigned URL.
func (s *S3) DisplayURL(ctx context.Context, key string) (string, error) {
	if s.public != "" {
		return s.public + "/" + (&url.URL{Path: key}).EscapedPath(), nil
	}
	return s.PresignGet(ctx, key, 24*time.Hour)
}

// Put implements Store.
func (s *S3) Put(ctx context.Context, key string, r io.Reader, size int64, contentType string) error {
	_, err := s.client.PutObject(ctx, s.bucket, key, r, size, minio.PutObjectOptions{ContentType: contentType})
	return err
}

// Stat implements Store.
func (s *S3) Stat(ctx context.Context, key string) (ObjectInfo, error) {
	info, err := s.client.StatObject(ctx, s.bucket, key, minio.StatObjectOptions{})
	if err != nil {
		var er minio.ErrorResponse
		if errors.As(err, &er) && (er.StatusCode == http.StatusNotFound || er.Code == "NoSuchKey") {
			return ObjectInfo{}, ErrNotFound
		}
		return ObjectInfo{}, err
	}
	return ObjectInfo{Size: info.Size, ContentType: info.ContentType}, nil
}

// Delete implements Store.
func (s *S3) Delete(ctx context.Context, key string) error {
	return s.client.RemoveObject(ctx, s.bucket, key, minio.RemoveObjectOptions{})
}
