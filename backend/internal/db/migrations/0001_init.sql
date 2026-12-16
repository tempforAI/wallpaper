-- Initial schema. Plain PostgreSQL 16; only built-in functions are used
-- (gen_random_uuid is built in since PostgreSQL 13).

CREATE TABLE users (
    id                     uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    email                  text UNIQUE CHECK (email = lower(email)),
    password_hash          text,
    phone                  text UNIQUE,
    apple_sub              text UNIQUE,
    display_name           text NOT NULL,
    bio                    text NOT NULL DEFAULT '',
    avatar_key             text,
    role                   text NOT NULL DEFAULT 'user' CHECK (role IN ('user', 'admin')),
    banned_at              timestamptz,
    ban_reason             text,
    membership_expires_at  timestamptz,
    membership_product_id  text,
    created_at             timestamptz NOT NULL DEFAULT now(),
    updated_at             timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX users_display_name_idx ON users (lower(display_name));

CREATE TABLE refresh_tokens (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id     uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    family_id   uuid NOT NULL,
    token_hash  bytea NOT NULL UNIQUE,
    expires_at  timestamptz NOT NULL,
    revoked_at  timestamptz,
    created_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX refresh_tokens_user_idx ON refresh_tokens (user_id);
CREATE INDEX refresh_tokens_family_idx ON refresh_tokens (family_id);

CREATE TABLE sms_codes (
    id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    phone        text NOT NULL,
    code_hash    bytea NOT NULL,
    attempts     int NOT NULL DEFAULT 0,
    expires_at   timestamptz NOT NULL,
    consumed_at  timestamptz,
    ip           text,
    created_at   timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX sms_codes_phone_idx ON sms_codes (phone, created_at DESC);

CREATE TABLE admin_sessions (
    token_hash  bytea PRIMARY KEY,
    user_id     uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    csrf_token  text NOT NULL,
    expires_at  timestamptz NOT NULL,
    created_at  timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE categories (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    slug        text NOT NULL UNIQUE,
    name        text NOT NULL,
    cover_url   text,
    sort        int NOT NULL DEFAULT 0,
    created_at  timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE uploads (
    key           text PRIMARY KEY,
    user_id       uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    role          text NOT NULL,
    content_type  text NOT NULL,
    size_bytes    bigint NOT NULL,
    created_at    timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX uploads_user_idx ON uploads (user_id);

CREATE TABLE wallpapers (
    id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    creator_id       uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    title            text NOT NULL,
    description      text NOT NULL DEFAULT '',
    kind             text NOT NULL CHECK (kind IN ('static', 'live', 'dynamic')),
    status           text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'rejected', 'removed')),
    reject_reason    text,
    access           text NOT NULL DEFAULT 'free' CHECK (access IN ('free', 'membership', 'paid')),
    price_tier       text,
    width            int NOT NULL DEFAULT 0,
    height           int NOT NULL DEFAULT 0,
    duration_ms      int,
    category_id      uuid REFERENCES categories (id) ON DELETE SET NULL,
    likes_count      int NOT NULL DEFAULT 0,
    favorites_count  int NOT NULL DEFAULT 0,
    comments_count   int NOT NULL DEFAULT 0,
    downloads_count  int NOT NULL DEFAULT 0,
    approved_at      timestamptz,
    deleted_at       timestamptz,
    created_at       timestamptz NOT NULL DEFAULT now(),
    updated_at       timestamptz NOT NULL DEFAULT now(),
    CHECK ((access = 'paid') = (price_tier IS NOT NULL))
);
CREATE INDEX wallpapers_feed_idx ON wallpapers (approved_at DESC, id DESC) WHERE status = 'approved';
CREATE INDEX wallpapers_status_idx ON wallpapers (status, created_at);
CREATE INDEX wallpapers_creator_idx ON wallpapers (creator_id, created_at DESC);
CREATE INDEX wallpapers_category_idx ON wallpapers (category_id);

CREATE TABLE wallpaper_assets (
    wallpaper_id  uuid NOT NULL REFERENCES wallpapers (id) ON DELETE CASCADE,
    role          text NOT NULL,
    key           text NOT NULL,
    content_type  text NOT NULL,
    width         int,
    height        int,
    size_bytes    bigint NOT NULL,
    duration_ms   int,
    PRIMARY KEY (wallpaper_id, role)
);
CREATE UNIQUE INDEX wallpaper_assets_key_idx ON wallpaper_assets (key);

CREATE TABLE wallpaper_tags (
    wallpaper_id  uuid NOT NULL REFERENCES wallpapers (id) ON DELETE CASCADE,
    tag           text NOT NULL,
    PRIMARY KEY (wallpaper_id, tag)
);
CREATE INDEX wallpaper_tags_tag_idx ON wallpaper_tags (tag);

CREATE TABLE likes (
    user_id       uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    wallpaper_id  uuid NOT NULL REFERENCES wallpapers (id) ON DELETE CASCADE,
    created_at    timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, wallpaper_id)
);
CREATE INDEX likes_wallpaper_idx ON likes (wallpaper_id, created_at);

CREATE TABLE favorites (
    user_id       uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    wallpaper_id  uuid NOT NULL REFERENCES wallpapers (id) ON DELETE CASCADE,
    created_at    timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, wallpaper_id)
);
CREATE INDEX favorites_wallpaper_idx ON favorites (wallpaper_id, created_at);

CREATE TABLE comments (
    id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    wallpaper_id  uuid NOT NULL REFERENCES wallpapers (id) ON DELETE CASCADE,
    user_id       uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    parent_id     uuid REFERENCES comments (id) ON DELETE CASCADE,
    body          text NOT NULL,
    created_at    timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX comments_wallpaper_idx ON comments (wallpaper_id, created_at DESC, id DESC);
CREATE INDEX comments_parent_idx ON comments (parent_id);
CREATE INDEX comments_user_idx ON comments (user_id);

CREATE TABLE follows (
    follower_id  uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    followee_id  uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    created_at   timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (follower_id, followee_id),
    CHECK (follower_id <> followee_id)
);
CREATE INDEX follows_followee_idx ON follows (followee_id, created_at DESC);

CREATE TABLE reports (
    id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    reporter_id  uuid REFERENCES users (id) ON DELETE SET NULL,
    target_type  text NOT NULL CHECK (target_type IN ('wallpaper', 'comment', 'user')),
    target_id    uuid NOT NULL,
    reason       text NOT NULL,
    status       text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'resolved')),
    resolved_by  uuid REFERENCES users (id) ON DELETE SET NULL,
    resolved_at  timestamptz,
    created_at   timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX reports_status_idx ON reports (status, created_at);

CREATE TABLE downloads (
    id               bigserial PRIMARY KEY,
    wallpaper_id     uuid NOT NULL REFERENCES wallpapers (id) ON DELETE CASCADE,
    user_id          uuid REFERENCES users (id) ON DELETE SET NULL,
    platform         text NOT NULL,
    member_download  boolean NOT NULL DEFAULT false,
    created_at       timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX downloads_wallpaper_idx ON downloads (wallpaper_id, created_at);
CREATE INDEX downloads_user_idx ON downloads (user_id, created_at DESC);
CREATE INDEX downloads_member_idx ON downloads (created_at) WHERE member_download;

CREATE TABLE purchases (
    id                       uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id                  uuid REFERENCES users (id) ON DELETE SET NULL,
    store                    text NOT NULL CHECK (store IN ('apple', 'google', 'mock')),
    product_id               text NOT NULL,
    kind                     text NOT NULL CHECK (kind IN ('wallpaper', 'membership')),
    wallpaper_id             uuid REFERENCES wallpapers (id) ON DELETE SET NULL,
    transaction_id           text NOT NULL,
    original_transaction_id  text,
    purchase_token           text,
    amount_cents             bigint NOT NULL,
    currency                 text NOT NULL,
    status                   text NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'expired', 'refunded')),
    environment              text,
    purchased_at             timestamptz NOT NULL,
    expires_at               timestamptz,
    refunded_at              timestamptz,
    created_at               timestamptz NOT NULL DEFAULT now(),
    UNIQUE (store, transaction_id)
);
CREATE INDEX purchases_user_idx ON purchases (user_id, purchased_at DESC);
CREATE INDEX purchases_owned_idx ON purchases (user_id, wallpaper_id) WHERE status = 'active' AND kind = 'wallpaper';
CREATE INDEX purchases_original_idx ON purchases (store, original_transaction_id);
CREATE INDEX purchases_token_idx ON purchases (store, purchase_token);
CREATE INDEX purchases_membership_month_idx ON purchases (purchased_at) WHERE kind = 'membership';

CREATE TABLE payouts (
    id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    creator_id    uuid REFERENCES users (id) ON DELETE SET NULL,
    amount_cents  bigint NOT NULL,
    currency      text NOT NULL,
    created_by    uuid REFERENCES users (id) ON DELETE SET NULL,
    created_at    timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE ledger_entries (
    id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    creator_id          uuid REFERENCES users (id) ON DELETE SET NULL,
    source              text NOT NULL CHECK (source IN ('sale', 'refund', 'membership_pool')),
    wallpaper_id        uuid REFERENCES wallpapers (id) ON DELETE SET NULL,
    purchase_id         uuid REFERENCES purchases (id) ON DELETE SET NULL,
    period              text,
    gross_cents         bigint NOT NULL,
    store_fee_cents     bigint NOT NULL,
    platform_fee_cents  bigint NOT NULL,
    creator_cents       bigint NOT NULL,
    currency            text NOT NULL,
    status              text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'paid')),
    payout_id           uuid REFERENCES payouts (id) ON DELETE SET NULL,
    paid_at             timestamptz,
    created_at          timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ledger_creator_idx ON ledger_entries (creator_id, created_at DESC);
CREATE UNIQUE INDEX ledger_sale_once_idx ON ledger_entries (purchase_id, source) WHERE purchase_id IS NOT NULL;
CREATE UNIQUE INDEX ledger_pool_once_idx ON ledger_entries (period, creator_id) WHERE source = 'membership_pool';

CREATE TABLE membership_pool_settlements (
    month                   text PRIMARY KEY,
    gross_cents             bigint NOT NULL,
    store_fee_cents         bigint NOT NULL,
    platform_fee_cents      bigint NOT NULL,
    pool_cents              bigint NOT NULL,
    member_downloads        bigint NOT NULL,
    currency                text NOT NULL,
    created_by              uuid REFERENCES users (id) ON DELETE SET NULL,
    created_at              timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE webhook_events (
    store        text NOT NULL,
    event_id     text NOT NULL,
    received_at  timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (store, event_id)
);
