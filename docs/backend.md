# Backend

Self-hosted Go service in `backend/` that implements [`api.md`](api.md). No hosted BaaS: PostgreSQL for data, any
S3-compatible bucket (or the local disk) for files, and the app stores for payments.

## Architecture

```
clients ──HTTPS──► reverse proxy (TLS) ──► api (Go, net/http)
                                             ├── PostgreSQL 16 (all data, migrations embedded)
                                             ├── object storage: S3 / MinIO / OSS / R2 / COS, or local disk
                                             ├── SMS: Twilio or Aliyun (console in development)
                                             └── Apple / Google: JWS verification, Play Developer API, webhooks
```

| Path | Contents |
|---|---|
| `cmd/server` | HTTP server; runs migrations on start; graceful shutdown on SIGINT/SIGTERM (30 s) |
| `cmd/seed` | Demo categories, users and 30 generated wallpapers (refuses `APP_ENV=production`) |
| `internal/api` | `/v1` JSON handlers, cursors, rate limits |
| `internal/admin` | Server-rendered admin console at `/admin` (Chinese UI, cookie session, CSRF, no JavaScript) |
| `internal/core` | Domain logic: wallpapers, entitlements, purchases, ledger, settlement, moderation |
| `internal/db` | pgx pool and `migrations/*.sql` (tracked in `schema_migrations`, applied under an advisory lock) |
| `internal/storage` | `Store` interface with `s3` (minio-go) and `local` (HMAC-signed `/files/...` URLs) drivers |
| `internal/payments` | StoreKit 2 JWS verification, App Store Server Notifications V2, Google Play API + RTDN |
| `internal/auth`, `internal/sms` | bcrypt, JWT (HS256, 1 h), refresh tokens, Sign in with Apple, SMS providers |

Request pipeline: CORS (only `/v1/`, only listed origins) → security headers → request id + structured `slog`
access log + panic recovery → handler. JSON bodies are capped at 1 MB. `GET /healthz` pings the database.

Key data rules:

- Wallpaper counters (`likes`, `favorites`, `comments`, `downloads`) are denormalised and updated in the same transaction
  as the row that changes them; downloads count once per user per day.
- Refresh tokens are random, stored as SHA-256 hashes, rotate on every use; reuse of a rotated token revokes the family.
- Phone codes are stored as HMAC hashes, valid 5 minutes, 5 attempts, 60 s resend, `SMS_DAILY_CAP` per number and
  `SMS_IP_HOURLY_CAP` per IP.
- Files are private. Feeds return signed display URLs for thumbnails/previews (never the original of a membership or paid
  item); `POST /v1/wallpapers/{id}/download` checks entitlement and returns 15-minute signed URLs.

## Running locally

Requirements: Go (version from `backend/go.mod`), PostgreSQL 16.

```sh
createdb wallpaper
cd backend
cp .env.example .env            # edit DATABASE_URL and JWT_SECRET
set -a; . ./.env; set +a
go run ./cmd/seed               # optional demo data (admin@example.com / admin12345)
go run ./cmd/server             # http://localhost:8080, admin console at /admin
```

With Docker (PostgreSQL + MinIO + API):

```sh
cd deploy
docker compose up -d --build
docker compose --profile seed run --rm seed
```

The compose file uses `S3_ENDPOINT=http://minio:9000` inside the network and `S3_PUBLIC_ENDPOINT=http://localhost:9000`
for presigned URLs, so phones on the LAN need `S3_PUBLIC_ENDPOINT`/`PUBLIC_BASE_URL` set to the machine's LAN address.

Tests (integration tests need PostgreSQL; each test gets its own database cloned from a migrated template, and they
are skipped when `TEST_DATABASE_URL` is unset):

```sh
cd backend
go vet ./...
TEST_DATABASE_URL=postgres://postgres@127.0.0.1:5432/wallpaper_test?sslmode=disable go test -race ./...
```

CI: `.github/workflows/backend.yml` runs gofmt, vet, build and the race tests against a `postgres:16` service, then
builds the Docker image and validates the compose file.

## Configuration

All configuration is environment variables (`backend/.env.example` lists them all). The server refuses to start on
invalid configuration and prints every problem.

| Variable | Default | Notes |
|---|---|---|
| `APP_ENV` | `development` | `production` forbids `SMS_PROVIDER=console` and `PAYMENTS_MOCK=true`, enables `Secure` cookies on https |
| `DATABASE_URL` | – | required, PostgreSQL URL |
| `HTTP_ADDR` | `:8080` | listen address |
| `PUBLIC_BASE_URL` | `http://localhost:8080` | external URL of the API; used for local-storage URLs and admin Origin checks |
| `JWT_SECRET` | – | required, ≥ 32 bytes; also keys SMS code hashes and local-storage signatures |
| `REFRESH_TOKEN_TTL_DAYS` | `60` | |
| `TRUST_PROXY_HEADERS` | `false` | `true` only behind a proxy that sets `X-Forwarded-For`/`X-Real-IP` (rate limits use the client IP) |
| `CORS_ALLOWED_ORIGINS` | empty | comma-separated browser origins; native apps do not need CORS |
| `LOG_FORMAT`, `LOG_LEVEL` | `json`, `info` | `text` for local reading |
| `STORAGE_DRIVER` | `local` | `local` or `s3` |
| `LOCAL_STORAGE_DIR` | `./data/storage` | files for the local driver; also caches the Apple root certificate |
| `S3_ENDPOINT`, `S3_BUCKET`, `S3_ACCESS_KEY`, `S3_SECRET_KEY` | – | required for `s3` |
| `S3_REGION`, `S3_USE_SSL`, `S3_PATH_STYLE` | `us-east-1`, `true`, `false` | |
| `S3_PUBLIC_ENDPOINT` | `S3_ENDPOINT` | host used in presigned URLs given to clients |
| `S3_PUBLIC_BASE_URL` | empty | optional public/CDN base for thumbnails and previews (only those; originals stay signed) |
| `SMS_PROVIDER` | `console` | `console` (logs the code), `twilio`, `aliyun` |
| `TWILIO_ACCOUNT_SID`, `TWILIO_AUTH_TOKEN`, `TWILIO_FROM` or `TWILIO_MESSAGING_SERVICE_SID` | – | Twilio |
| `ALIYUN_ACCESS_KEY_ID`, `ALIYUN_ACCESS_KEY_SECRET`, `ALIYUN_SMS_SIGN_NAME`, `ALIYUN_SMS_TEMPLATE_CODE`, `ALIYUN_SMS_ENDPOINT` | – | Aliyun Dysms; the template must contain `${code}` |
| `SMS_DAILY_CAP`, `SMS_IP_HOURLY_CAP` | `10`, `20` | |
| `APPLE_BUNDLE_IDS` | empty | comma-separated; enables Sign in with Apple and App Store purchases |
| `APPLE_ROOT_CA_PATH` | empty | path to `AppleRootCA-G3.cer`; strongly recommended in production (see below) |
| `APPLE_ENVIRONMENT` | `Production` | currently informational: Production and Sandbox transactions are both accepted (App Review uses Sandbox) |
| `GOOGLE_PACKAGE_NAME`, `GOOGLE_SERVICE_ACCOUNT_JSON` | – | enables Google Play; the JSON may be inline or a file path |
| `GOOGLE_RTDN_TOKEN` | empty | shared secret expected as `?token=` on the RTDN push URL; the Google webhook answers 503 until it is set |
| `PAYMENTS_MOCK` | `false` | enables `POST /v1/purchases/mock` (development only) |
| `STORE_FEE_PERCENT`, `PLATFORM_FEE_PERCENT` | `30`, `30` | revenue split |
| `CURRENCY` | `CNY` | |
| `MEMBERSHIP_PRODUCTS` | monthly 12.00 / yearly 98.00 | `id:period:price_cents:apple_id:google_id,...` |
| `PRICE_TIERS` | tier1 6.00 / tier2 12.00 / tier3 30.00 | `id:price_cents:apple_id:google_id,...` |
| `ADMIN_BOOTSTRAP_EMAIL`, `ADMIN_BOOTSTRAP_PASSWORD` | empty | creates or promotes this admin at startup |

Catalog prices must match the prices configured in App Store Connect / Play Console; the ledger uses the catalog price.

## Storage providers

`STORAGE_DRIVER=s3` works with any S3-compatible service. Keep the bucket private; the API signs every URL.
Uploads are presigned `PUT`s that bind `Content-Type`; the API checks size and type with a `HEAD` before publishing.

| Provider | Settings |
|---|---|
| AWS S3 | `S3_ENDPOINT=https://s3.<region>.amazonaws.com`, `S3_REGION=<region>` |
| Aliyun OSS | `S3_ENDPOINT=https://oss-<region>.aliyuncs.com`, `S3_REGION=oss-<region>`, virtual-host style (`S3_PATH_STYLE=false`) |
| Cloudflare R2 | `S3_ENDPOINT=https://<account>.r2.cloudflarestorage.com`, `S3_REGION=auto` |
| Tencent COS | `S3_ENDPOINT=https://cos.<region>.myqcloud.com`, `S3_REGION=<region>` |
| MinIO | `S3_ENDPOINT=http://minio:9000`, `S3_USE_SSL=false`, `S3_PATH_STYLE=true` |

Configure bucket CORS to allow `PUT` from your web origins only if a browser uploads directly (native apps do not need it).
Set `S3_PUBLIC_BASE_URL` to a CDN in front of the bucket if thumbnails/previews should be cacheable public URLs.

## Apple

1. Set `APPLE_BUNDLE_IDS` to the iOS/macOS bundle ids (Sign in with Apple `aud` and StoreKit `bundleId` must match).
2. Root certificate: download `AppleRootCA-G3.cer` from https://www.apple.com/certificateauthority/ , verify its
   fingerprint against Apple's page, and set `APPLE_ROOT_CA_PATH`. Without it the server downloads the file once from
   Apple, checks that it is the self-signed "Apple Root CA - G3", logs its SHA-256 fingerprint and caches it in
   `LOCAL_STORAGE_DIR/.cache`.
3. Verification: the `x5c` chain must chain to that root, the leaf must carry OID `1.2.840.113635.100.6.11.1` and the
   intermediate OID `1.2.840.113635.100.6.2.1`, the ES256 signature must verify, and the bundle id must be allowed.
4. Clients purchase with `appAccountToken = <user id>` and send `jwsRepresentation` to `POST /v1/purchases/apple`.
5. App Store Connect → App Information → App Store Server Notifications: Version 2, URL
   `https://<host>/v1/webhooks/apple` (production and sandbox). Handled: `SUBSCRIBED`, `DID_RENEW`, `OFFER_REDEEMED`,
   upgrades, `EXPIRED`, `GRACE_PERIOD_EXPIRED`, `REFUND`, `REVOKE`.

## Google Play

1. Create a service account, grant it access in Play Console (View financial data, Manage orders and subscriptions),
   and set `GOOGLE_SERVICE_ACCOUNT_JSON` and `GOOGLE_PACKAGE_NAME`.
2. Real-time developer notifications: create a Pub/Sub topic, set it in Play Console → Monetisation setup, and add a
   push subscription to `https://<host>/v1/webhooks/google?token=<GOOGLE_RTDN_TOKEN>`.
3. Clients call `POST /v1/purchases/google` and consume/acknowledge only after a 200. Subscription notifications
   re-query the Play API; voided purchases are refunded in the ledger.

## Revenue

- Sale of a paid wallpaper: store fee = `STORE_FEE_PERCENT` of the gross, platform fee = `PLATFORM_FEE_PERCENT` of what
  is left, creator gets the rest (600 → 180 / 126 / 294). A refund adds a negative `refund` ledger entry.
- Membership pool (monthly, admin-triggered after the month ends, UTC): membership revenue of purchases made in the
  month, minus store and platform fees, is split between creators by distinct (member, wallpaper) downloads of
  `membership` items in that month (largest-remainder rounding). Settling is idempotent per month.
- `mark-paid` marks all pending entries of a creator as paid and records a payout (actual money transfer is manual).

## Admins

- Console: `https://<host>/admin` (email + password accounts with role `admin`).
- Create the first admin with `ADMIN_BOOTSTRAP_EMAIL`/`ADMIN_BOOTSTRAP_PASSWORD`, or run
  `UPDATE users SET role = 'admin' WHERE email = '...'`. Email addresses are not verified, so the role is never
  granted from an email address at sign-up or login.
- Console sessions last 12 h, are stored hashed, and every form carries a CSRF token; logins are limited to 10 per 10 min
  per IP.

## Production checklist

- `APP_ENV=production`, a random `JWT_SECRET` (`openssl rand -base64 48`), real SMS and store credentials,
  `APPLE_ROOT_CA_PATH`, `PAYMENTS_MOCK=false`.
- TLS-terminating reverse proxy (Caddy/nginx) in front; set `TRUST_PROXY_HEADERS=true` only then.
- `PUBLIC_BASE_URL` and `S3_PUBLIC_ENDPOINT` must be the public https hosts.
- Back up PostgreSQL (e.g. daily `pg_dump`) and the bucket.
- Run several API replicas if needed; migrations take an advisory lock. Rate limits are per process (in memory).

## Migrating from Supabase

| Supabase | Here |
|---|---|
| Auth (email, phone OTP, Apple) | `users`, `refresh_tokens`, `sms_codes`; `/v1/auth/*` |
| `auth.users.id` | `users.id` (UUID; can be imported as-is) |
| Storage buckets | S3-compatible bucket via `STORAGE_DRIVER=s3`; object keys are stored in `wallpaper_assets.key` |
| Row Level Security | enforced in Go handlers (`internal/core` entitlement and ownership checks) |
| Edge functions / webhooks | `/v1/webhooks/apple`, `/v1/webhooks/google` |
| Realtime | not used; clients poll |

To import users, copy `id`, `email`, `phone` and `encrypted_password` (bcrypt hashes are compatible) into
`users.id`, `email`, `phone`, `password_hash`. For Apple users also copy the Apple `sub` (Supabase `auth.identities`)
into `users.apple_sub`, otherwise their next Apple sign-in creates a new account.
