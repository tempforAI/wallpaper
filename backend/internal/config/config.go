// Package config loads the server configuration from environment variables.
package config

import (
	"errors"
	"fmt"
	"os"
	"strconv"
	"strings"
	"time"
)

// Config is the full runtime configuration. Every field maps to an env var
// documented in docs/backend.md and backend/.env.example.
type Config struct {
	DatabaseURL   string
	HTTPAddr      string
	PublicBaseURL string
	JWTSecret     []byte
	Env           string // "development" or "production"

	AccessTokenTTL  time.Duration
	RefreshTokenTTL time.Duration

	TrustProxyHeaders  bool
	CORSAllowedOrigins []string

	StorageDriver   string // "local" or "s3"
	LocalStorageDir string
	S3              S3Config

	SMSProvider string // "console", "twilio" or "aliyun"
	Twilio      TwilioConfig
	Aliyun      AliyunSMSConfig
	SMSDailyCap int
	SMSIPHourly int

	AppleBundleIDs   []string
	AppleRootCAPath  string
	AppleEnvironment string // "Production" or "Sandbox"

	GooglePackageName        string
	GoogleServiceAccountJSON string // JSON content or a path to a JSON file
	GoogleRTDNToken          string

	PaymentsMock       bool
	StoreFeePercent    int
	PlatformFeePercent int
	Catalog            Catalog

	AdminEmails            []string
	AdminBootstrapEmail    string
	AdminBootstrapPassword string
}

// S3Config configures the S3-compatible storage driver.
type S3Config struct {
	Endpoint        string
	PresignEndpoint string
	Region          string
	Bucket          string
	AccessKey       string
	SecretKey       string
	UseSSL          bool
	PathStyle       bool
	PublicBaseURL   string // optional CDN/public URL for display images
}

// TwilioConfig holds Twilio credentials.
type TwilioConfig struct {
	AccountSID          string
	AuthToken           string
	From                string
	MessagingServiceSID string
}

// AliyunSMSConfig holds Aliyun Dysms credentials.
type AliyunSMSConfig struct {
	AccessKeyID     string
	AccessKeySecret string
	SignName        string
	TemplateCode    string
	Endpoint        string
}

// Load reads the configuration from the process environment.
func Load() (*Config, error) { return LoadFrom(os.Getenv) }

// LoadFrom reads the configuration using the given lookup function.
func LoadFrom(get func(string) string) (*Config, error) {
	str := func(k, def string) string {
		if v := strings.TrimSpace(get(k)); v != "" {
			return v
		}
		return def
	}
	var errs []error
	integer := func(k string, def int) int {
		v := str(k, "")
		if v == "" {
			return def
		}
		n, err := strconv.Atoi(v)
		if err != nil {
			errs = append(errs, fmt.Errorf("%s: %w", k, err))
			return def
		}
		return n
	}
	boolean := func(k string, def bool) bool {
		v := str(k, "")
		if v == "" {
			return def
		}
		b, err := strconv.ParseBool(v)
		if err != nil {
			errs = append(errs, fmt.Errorf("%s: %w", k, err))
			return def
		}
		return b
	}

	c := &Config{
		DatabaseURL:        str("DATABASE_URL", ""),
		HTTPAddr:           str("HTTP_ADDR", ":8080"),
		PublicBaseURL:      strings.TrimRight(str("PUBLIC_BASE_URL", "http://localhost:8080"), "/"),
		JWTSecret:          []byte(str("JWT_SECRET", "")),
		Env:                str("APP_ENV", "development"),
		AccessTokenTTL:     time.Hour,
		RefreshTokenTTL:    time.Duration(integer("REFRESH_TOKEN_TTL_DAYS", 60)) * 24 * time.Hour,
		TrustProxyHeaders:  boolean("TRUST_PROXY_HEADERS", false),
		CORSAllowedOrigins: list(str("CORS_ALLOWED_ORIGINS", "")),
		StorageDriver:      str("STORAGE_DRIVER", "local"),
		LocalStorageDir:    str("LOCAL_STORAGE_DIR", "./data/storage"),
		S3: S3Config{
			Endpoint:        str("S3_ENDPOINT", ""),
			PresignEndpoint: str("S3_PUBLIC_ENDPOINT", ""),
			Region:          str("S3_REGION", "us-east-1"),
			Bucket:          str("S3_BUCKET", ""),
			AccessKey:       str("S3_ACCESS_KEY", ""),
			SecretKey:       str("S3_SECRET_KEY", ""),
			UseSSL:          boolean("S3_USE_SSL", true),
			PathStyle:       boolean("S3_PATH_STYLE", false),
			PublicBaseURL:   strings.TrimRight(str("S3_PUBLIC_BASE_URL", ""), "/"),
		},
		SMSProvider: str("SMS_PROVIDER", "console"),
		Twilio: TwilioConfig{
			AccountSID:          str("TWILIO_ACCOUNT_SID", ""),
			AuthToken:           str("TWILIO_AUTH_TOKEN", ""),
			From:                str("TWILIO_FROM", ""),
			MessagingServiceSID: str("TWILIO_MESSAGING_SERVICE_SID", ""),
		},
		Aliyun: AliyunSMSConfig{
			AccessKeyID:     str("ALIYUN_ACCESS_KEY_ID", ""),
			AccessKeySecret: str("ALIYUN_ACCESS_KEY_SECRET", ""),
			SignName:        str("ALIYUN_SMS_SIGN_NAME", ""),
			TemplateCode:    str("ALIYUN_SMS_TEMPLATE_CODE", ""),
			Endpoint:        str("ALIYUN_SMS_ENDPOINT", "https://dysmsapi.aliyuncs.com/"),
		},
		SMSDailyCap:              integer("SMS_DAILY_CAP", 10),
		SMSIPHourly:              integer("SMS_IP_HOURLY_CAP", 20),
		AppleBundleIDs:           list(str("APPLE_BUNDLE_IDS", "")),
		AppleRootCAPath:          str("APPLE_ROOT_CA_PATH", ""),
		AppleEnvironment:         str("APPLE_ENVIRONMENT", "Production"),
		GooglePackageName:        str("GOOGLE_PACKAGE_NAME", ""),
		GoogleServiceAccountJSON: str("GOOGLE_SERVICE_ACCOUNT_JSON", ""),
		GoogleRTDNToken:          str("GOOGLE_RTDN_TOKEN", ""),
		PaymentsMock:             boolean("PAYMENTS_MOCK", false),
		StoreFeePercent:          integer("STORE_FEE_PERCENT", 30),
		PlatformFeePercent:       integer("PLATFORM_FEE_PERCENT", 30),
		AdminEmails:              lowerList(str("ADMIN_EMAILS", "")),
		AdminBootstrapEmail:      strings.ToLower(str("ADMIN_BOOTSTRAP_EMAIL", "")),
		AdminBootstrapPassword:   str("ADMIN_BOOTSTRAP_PASSWORD", ""),
	}

	cat, err := ParseCatalog(
		str("CURRENCY", "CNY"),
		str("MEMBERSHIP_PRODUCTS", DefaultMembershipProducts),
		str("PRICE_TIERS", DefaultPriceTiers),
	)
	if err != nil {
		errs = append(errs, err)
	}
	c.Catalog = cat

	if c.DatabaseURL == "" {
		errs = append(errs, errors.New("DATABASE_URL is required"))
	}
	if len(c.JWTSecret) < 32 {
		errs = append(errs, errors.New("JWT_SECRET must be at least 32 bytes"))
	}
	if c.StoreFeePercent < 0 || c.StoreFeePercent > 100 || c.PlatformFeePercent < 0 || c.PlatformFeePercent > 100 {
		errs = append(errs, errors.New("fee percentages must be within 0..100"))
	}
	switch c.StorageDriver {
	case "local":
	case "s3":
		if c.S3.Endpoint == "" || c.S3.Bucket == "" {
			errs = append(errs, errors.New("S3_ENDPOINT and S3_BUCKET are required for STORAGE_DRIVER=s3"))
		}
	default:
		errs = append(errs, fmt.Errorf("unknown STORAGE_DRIVER %q", c.StorageDriver))
	}
	switch c.SMSProvider {
	case "console", "twilio", "aliyun":
	default:
		errs = append(errs, fmt.Errorf("unknown SMS_PROVIDER %q", c.SMSProvider))
	}
	if c.SMSProvider == "console" && c.Env == "production" {
		errs = append(errs, errors.New("SMS_PROVIDER=console is not allowed when APP_ENV=production"))
	}
	if c.PaymentsMock && c.Env == "production" {
		errs = append(errs, errors.New("PAYMENTS_MOCK is not allowed when APP_ENV=production"))
	}
	if err := errors.Join(errs...); err != nil {
		return nil, err
	}
	return c, nil
}

// IsAdminEmail reports whether email is listed in ADMIN_EMAILS.
func (c *Config) IsAdminEmail(email string) bool {
	email = strings.ToLower(strings.TrimSpace(email))
	if email == "" {
		return false
	}
	for _, e := range c.AdminEmails {
		if e == email {
			return true
		}
	}
	return email == c.AdminBootstrapEmail
}

// SecureCookies reports whether cookies should carry the Secure flag.
func (c *Config) SecureCookies() bool { return strings.HasPrefix(c.PublicBaseURL, "https://") }

func list(s string) []string {
	var out []string
	for _, p := range strings.Split(s, ",") {
		if p = strings.TrimSpace(p); p != "" {
			out = append(out, p)
		}
	}
	return out
}

func lowerList(s string) []string {
	out := list(s)
	for i := range out {
		out[i] = strings.ToLower(out[i])
	}
	return out
}
