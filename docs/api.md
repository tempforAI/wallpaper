# Wallpaper API (v1)

All three clients (macOS, iOS, Android) talk to the self-hosted backend in `backend/` through this API.

## Conventions

- Base URL: `https://<host>/v1` (local dev: `http://localhost:8080/v1`).
- JSON everywhere, `snake_case` keys, timestamps are RFC 3339 strings in UTC, ids are UUID strings.
- Auth: `Authorization: Bearer <access_token>`. Endpoints marked **auth** require it; endpoints marked *optional auth* return viewer-specific fields (`viewer`) when a token is sent.
- Paging: list endpoints take `cursor` and `limit` (default 20, max 50) and return
  `{"items": [...], "next_cursor": "opaque-string-or-null"}`.
- Errors: non-2xx with `{"error": {"code": "snake_case_code", "message": "human readable"}}`.
  Common codes: `bad_request`, `unauthorized`, `forbidden`, `not_found`, `conflict`,
  `rate_limited`, `payment_required`, `invalid_code`, `internal`, plus two `503` codes:
  `sms_unavailable` (the SMS provider failed) and `unavailable` (the requested store, Apple or Google, is not configured on the server).
  `413` (`bad_request`) is returned for bodies over the size limit; `429` responses carry a `Retry-After` header.
- Money: integer minor units (`amount_cents`) plus ISO currency (`CNY` by default).

## Objects

### UserSummary
```json
{"id": "uuid", "display_name": "Alice", "avatar_url": "https://... or null"}
```

### UserProfile
```json
{
  "id": "uuid", "display_name": "Alice", "avatar_url": null, "bio": "",
  "stats": {"followers": 10, "following": 3, "wallpapers": 12, "likes_received": 340},
  "viewer": {"following": false, "is_self": false},
  "created_at": "2026-12-16T00:00:00Z"
}
```

### Me
```json
{
  "id": "uuid", "display_name": "Alice", "avatar_url": null, "bio": "",
  "email": "a@example.com or null", "phone": "+8613800000000 or null", "has_apple": false,
  "role": "user | admin",
  "membership": {"active": true, "expires_at": "2027-01-16T00:00:00Z or null", "product_id": "member_monthly or null"},
  // product_id is the store product id of the purchase that set expires_at
  // (Apple or Google id; the catalog id, e.g. "monthly", for mock purchases)
  "created_at": "..."
}
```

### Wallpaper
```json
{
  "id": "uuid",
  "title": "Aurora",
  "description": "",
  "kind": "static | live | dynamic",
  "status": "pending | approved | rejected | removed",
  "reject_reason": null,
  "access": "free | membership | paid",
  "price": {"tier": "tier1", "amount_cents": 600, "currency": "CNY",
            "apple_product_id": "com.tempforai.wallpaper.tier1", "google_product_id": "wallpaper_tier1"},
  "width": 3840, "height": 2160, "duration_ms": null,
  "thumbnail_url": "https://...", "preview_url": "https://...", "preview_video_url": null,
  "category": {"id": "uuid", "slug": "nature", "name": "自然", "cover_url": null},
  "tags": ["ocean", "4k"],
  "creator": {UserSummary},
  "stats": {"likes": 1, "favorites": 2, "comments": 3, "downloads": 4},
  "viewer": {"liked": false, "favorited": false, "owned": false, "entitled": true},
  "created_at": "..."
}
```
- `kind`: `static` = still image; `live` = looping video (Mac video desktop, iOS Live Photo, Android live wallpaper);
  `dynamic` = macOS time-of-day HEIC (other platforms use the preview image).
- `price` is `null` unless `access == "paid"`.
- `viewer.entitled` = the viewer may download the full asset (free, or member for `membership`, or owned for `paid`).
  `viewer` is always present; for anonymous callers everything is false except `entitled` for free items.

### Asset (only returned by the download endpoint)
```json
{"role": "original | video | live_photo_image | live_photo_video | preview | preview_video | thumbnail",
 "url": "https://signed-url", "content_type": "image/jpeg", "width": 3840, "height": 2160,
 "size_bytes": 123456, "duration_ms": null}
```

### Comment
```json
{"id": "uuid", "wallpaper_id": "uuid", "parent_id": null, "body": "好看!", "user": {UserSummary},
 "created_at": "...", "can_delete": false}
```

### Category
```json
{"id": "uuid", "slug": "nature", "name": "自然", "cover_url": null}
```

### Purchase
```json
{"id": "uuid", "store": "apple | google | mock", "product_id": "...", "wallpaper_id": "uuid or null",
 "kind": "wallpaper | membership", "amount_cents": 600, "currency": "CNY",
 "status": "active | expired | refunded", "purchased_at": "...", "expires_at": null}
```

### AuthResponse
```json
{"access_token": "jwt", "refresh_token": "opaque", "expires_in": 3600, "user": {Me}}
```

## Endpoints

### Health
- `GET /healthz` → `{"status": "ok"}` (no `/v1` prefix)

### Auth
| Method | Path | Body | Result |
|---|---|---|---|
| POST | `/v1/auth/email/register` | `{"email","password","display_name"}` | AuthResponse (201) |
| POST | `/v1/auth/email/login` | `{"email","password"}` | AuthResponse |
| POST | `/v1/auth/phone/send-code` | `{"phone"}` (E.164, e.g. `+8613800000000`) | `{"sent": true, "retry_after": 60}` |
| POST | `/v1/auth/phone/verify` | `{"phone","code"}` | AuthResponse (creates the account on first login) |
| POST | `/v1/auth/apple` | `{"identity_token","display_name"?}` | AuthResponse |
| POST | `/v1/auth/refresh` | `{"refresh_token"}` | AuthResponse |
| POST | `/v1/auth/logout` | `{"refresh_token"}` | 204 |

Password rules: at least 8 characters. Phone codes are 6 digits, valid 5 minutes, 1 send per 60 s per number.
In development (`SMS_PROVIDER=console`) the code is printed in the server log and `000000` is **not** accepted.

### Me (auth)
- `GET /v1/me` → Me
- `PATCH /v1/me` `{"display_name"?, "bio"?, "avatar_key"?}` → Me (`avatar_key` comes from an upload with role `avatar`)
- `DELETE /v1/me` → 204 (deletes the account and its content; required by App Store review)
- `POST /v1/me/link/phone` `{"phone","code"}`, `POST /v1/me/link/email` `{"email","password"}`, `POST /v1/me/link/apple` `{"identity_token"}` → Me
- `GET /v1/me/wallpapers?status=` → Page<Wallpaper> (own uploads, any status)
- `GET /v1/me/favorites` → Page<Wallpaper>
- `GET /v1/me/likes` → Page<Wallpaper>
- `GET /v1/me/downloads` → Page<Wallpaper>
- `GET /v1/me/purchases` → Page<Purchase>

### Feed and discovery (optional auth)
- `GET /v1/feed?tab=recommended|latest|popular|following&category=<slug>&tag=<name>&kind=<kind>&access=<access>&cursor&limit` → Page<Wallpaper>
  (`following` requires auth)
- `GET /v1/search?q=<text>&kind=&cursor&limit` → Page<Wallpaper> (title, description, tags, creator name)
- `GET /v1/search/users?q=` → Page<UserProfile>
- `GET /v1/categories` → `{"items": [Category]}`
- `GET /v1/tags/popular?limit=30` → `{"items": [{"name": "ocean", "count": 12}]}`

### Wallpapers
- `GET /v1/wallpapers/{id}` (optional auth) → Wallpaper. Non-approved items are only visible to their creator and admins.
- `GET /v1/wallpapers/{id}/related` → Page<Wallpaper>
- `POST /v1/wallpapers/{id}/download` (optional auth) `{"platform": "macos|ios|android"}` →
  `{"assets": [Asset], "expires_at": "..."}`; `402 payment_required` when not entitled, `401` for non-free items without auth.
- `POST /v1/wallpapers/{id}/like` / `DELETE` (auth) → `{"liked": true, "likes": 12}`
- `POST /v1/wallpapers/{id}/favorite` / `DELETE` (auth) → `{"favorited": true, "favorites": 3}`
- `GET /v1/wallpapers/{id}/comments?cursor` → Page<Comment> (newest first)
- `POST /v1/wallpapers/{id}/comments` (auth) `{"body", "parent_id"?}` → Comment (201). Body 1–500 chars.
- `DELETE /v1/comments/{id}` (auth, author or admin) → 204
- `POST /v1/reports` (auth) `{"target_type": "wallpaper|comment|user", "target_id", "reason"}` → 201

### Publishing (auth)
1. `POST /v1/uploads` `{"filename","content_type","size_bytes","role"}` →
   `{"key","upload_url","method":"PUT","headers":{"Content-Type":"..."},"expires_at"}`.
   The client then `PUT`s the raw bytes to `upload_url` with those headers.
   Allowed roles: `original`, `video`, `live_photo_image`, `live_photo_video`, `preview`, `preview_video`, `thumbnail`, `avatar`.
   Limits: images 50 MB, video 300 MB. Allowed types: `image/jpeg`, `image/png`, `image/heic`, `image/webp`, `video/mp4`, `video/quicktime`.
2. `POST /v1/wallpapers`
   ```json
   {"title": "Aurora", "description": "", "kind": "static", "category_id": "uuid or null",
    "tags": ["ocean"], "access": "free", "price_tier": null,
    "assets": [{"role": "original", "key": "...", "content_type": "image/jpeg",
                "width": 3840, "height": 2160, "size_bytes": 123, "duration_ms": null},
               {"role": "thumbnail", "key": "...", "content_type": "image/jpeg", "width": 540, "height": 960, "size_bytes": 12}]}
   ```
   → Wallpaper with `status: "pending"` (201). Required assets: `original` for static/dynamic, `video` for live; a
   `thumbnail` is required for every kind (clients render it; video poster frame for live).
   The item goes live after an admin approves it.
- `PATCH /v1/wallpapers/{id}` (owner) `{"title"?, "description"?, "tags"?, "category_id"?}` → Wallpaper
- `DELETE /v1/wallpapers/{id}` (owner or admin) → 204

### Social (optional auth)
- `GET /v1/users/{id}` → UserProfile
- `GET /v1/users/{id}/wallpapers?cursor` → Page<Wallpaper> (approved only)
- `GET /v1/users/{id}/followers`, `GET /v1/users/{id}/following` → Page<UserProfile>
- `POST /v1/users/{id}/follow` / `DELETE` (auth) → `{"following": true, "followers": 11}`

### Store and payments (auth)
- `GET /v1/store/products` (no auth) →
  ```json
  {"memberships": [{"id": "monthly", "period": "P1M", "apple_product_id": "com.tempforai.wallpaper.member.monthly",
                    "google_product_id": "member_monthly", "amount_cents": 1200, "currency": "CNY"}],
   "tiers": [{"id": "tier1", "apple_product_id": "com.tempforai.wallpaper.tier1",
              "google_product_id": "wallpaper_tier1", "amount_cents": 600, "currency": "CNY"}],
   "mock_enabled": false}
  ```
- `POST /v1/purchases/apple` `{"signed_transaction": "<StoreKit 2 jwsRepresentation>", "wallpaper_id": "uuid or null"}` → `{"purchase": Purchase, "me": Me}`
  Clients must set `appAccountToken` to the user's id when purchasing.
- `POST /v1/purchases/google` `{"product_id", "purchase_token", "wallpaper_id": "uuid or null", "subscription": false}` → same.
  Clients consume (tiers) or acknowledge (subscriptions) only after this returns 200.
- `POST /v1/purchases/mock` `{"product_id", "wallpaper_id"}` → same; only when `mock_enabled` (development).
- `POST /v1/webhooks/apple` (App Store Server Notifications V2), `POST /v1/webhooks/google` (Play RTDN via Pub/Sub push) — server to server.
  When `GOOGLE_RTDN_TOKEN` is set, the Pub/Sub push URL must be `/v1/webhooks/google?token=<GOOGLE_RTDN_TOKEN>` (otherwise 401).
  Both return 200 with an empty body once processed (non-2xx makes the store retry); redeliveries are de-duplicated.

Tier products are consumables; the backend records which wallpaper each transaction unlocked.
Membership unlocks every `membership` item. `paid` items must be bought one by one.

### Creator earnings (auth)
- `GET /v1/creator/earnings` → `{"currency": "CNY", "pending_cents": 0, "paid_cents": 0, "entries": Page<LedgerEntry>}`
  LedgerEntry: `{"id","source":"sale|refund|membership_pool","wallpaper_id","period","gross_cents","store_fee_cents","platform_fee_cents","creator_cents","status":"pending|paid","created_at"}`
  `refund` entries carry negative amounts that reverse a refunded sale; `period` is `"2026-12"` for `membership_pool` entries, otherwise `null`.
  Split: store fee = `STORE_FEE_PERCENT` of gross, platform fee = `PLATFORM_FEE_PERCENT` of the remainder, creator gets the rest
  (600 → 180 / 126 / 294 with the 30 % / 30 % defaults).

### Admin (role `admin`)
JSON under `/v1/admin/*` and a web console at `/admin`:
- `GET /v1/admin/wallpapers?status=pending` → Page<Wallpaper>
- `POST /v1/admin/wallpapers/{id}/approve`, `POST /v1/admin/wallpapers/{id}/reject` `{"reason"}`, `POST /v1/admin/wallpapers/{id}/remove` `{"reason"}` → Wallpaper
- `GET /v1/admin/reports?status=open` → Page<Report>, `POST /v1/admin/reports/{id}/resolve` → 204
  Report: `{"id","reporter_id","target_type","target_id","reason","status":"open|resolved","resolved_at","created_at"}` (also the 201 body of `POST /v1/reports`)
- `GET /v1/admin/categories` → `{"items": [Category]}` *(addition)*
- `POST /v1/admin/categories` `{"slug","name","sort","cover_url"?}` → Category (201), `PATCH /v1/admin/categories/{id}` → Category, `DELETE` → 204
- `POST /v1/admin/users/{id}/ban` `{"reason"?}`, `POST /v1/admin/users/{id}/unban` → 204. Banning revokes all sessions; admins cannot be banned (403).
- `GET /v1/admin/dashboard` *(addition)* →
  `{"users","new_users_7d","members","wallpapers","pending_wallpapers","open_reports","downloads_7d","revenue_30d_cents","pending_payout_cents"}`
- `GET /v1/admin/payouts` *(addition)* → `{"currency", "items": [{"creator_id","display_name","pending_cents","paid_cents"}]}`
- `POST /v1/admin/payouts/membership-pool` `{"month": "2026-12"}` (splits the month's membership revenue by member downloads) →
  `{"month","gross_cents","store_fee_cents","platform_fee_cents","pool_cents","member_downloads","currency",
    "shares": [{"creator_id","downloads","creator_cents"}],"already_settled","created_at"}`.
  Only months that have ended (UTC) can be settled; settling the same month again returns the stored result with `already_settled: true`.
- `POST /v1/admin/payouts/mark-paid` `{"creator_id"}` → `{"id","creator_id","amount_cents","currency","entries","created_at"}`
  (marks all pending ledger entries paid; 409 `conflict` when the pending balance is not positive)

## Backend behaviour notes

These describe how `backend/` implements the contract above where the contract leaves room:

- Phone codes: max 5 wrong attempts per code, max `SMS_DAILY_CAP` sends per number per day and `SMS_IP_HOURLY_CAP` per client IP per hour
  (`429 rate_limited` with `Retry-After`). `invalid_code` covers wrong, expired and exhausted codes.
- Refresh tokens rotate on every use; reusing an already-rotated refresh token revokes the whole session family (`401`).
  Banned accounts get `403 forbidden` on every authenticated call.
- `platform` in the download body is optional (`"unknown"` when absent). `stats.downloads` counts at most one download per user per day.
  Download URLs are valid for 15 minutes (`expires_at`).
- `thumbnail_url` / `preview_url` never expose the `original` asset of membership or paid items.
- Deleting a wallpaper that someone has bought hides it everywhere but keeps it downloadable for its buyers; deleting an account
  with sold items anonymises the creator instead of deleting those items.
- Purchases are idempotent per store transaction id. An Apple transaction whose `appAccountToken` names another user is rejected (403).
  Refunds (Apple `REFUND`/`REVOKE`, Google voided purchases and revoked subscriptions) mark the purchase `refunded`, recompute membership
  and reverse the creator's ledger entry.
- Google RTDN subscription events re-query the Play Developer API and apply the current state.
