// Command seed fills a fresh database with demo categories, users and ~30
// approved demo wallpapers (generated gradient PNGs stored through the
// configured storage driver). It is idempotent: categories are upserted and
// demo content is only created once.
//
// Environment: the same variables as the server, plus optional
// SEED_ADMIN_EMAIL / SEED_ADMIN_PASSWORD (default admin@example.com /
// admin12345) and SEED_CREATOR_PASSWORD (default demo12345). It refuses to
// run with APP_ENV=production unless SEED_ALLOW_PRODUCTION=true.
package main

import (
	"bytes"
	"context"
	"fmt"
	"image"
	"image/color"
	"image/png"
	"log/slog"
	"math"
	"math/rand/v2"
	"os"
	"strings"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/tempforAI/wallpaper/backend/internal/auth"
	"github.com/tempforAI/wallpaper/backend/internal/config"
	"github.com/tempforAI/wallpaper/backend/internal/db"
	"github.com/tempforAI/wallpaper/backend/internal/logging"
	"github.com/tempforAI/wallpaper/backend/internal/server"
	"github.com/tempforAI/wallpaper/backend/internal/storage"
)

var categories = []struct{ slug, name string }{
	{"nature", "自然"}, {"city", "城市"}, {"anime", "动漫"}, {"abstract", "抽象"},
	{"minimal", "极简"}, {"space", "太空"}, {"animals", "动物"}, {"games", "游戏"},
}

var creators = []struct{ email, name, bio string }{
	{"creator1@example.com", "光影工作室", "演示账号：渐变与光影。"},
	{"creator2@example.com", "像素旅人", "演示账号：城市与游戏主题。"},
	{"creator3@example.com", "星河漫游", "演示账号：太空与自然。"},
}

var titleWords = []string{"晨曦", "极光", "海风", "暮色", "霓虹", "星云", "薄荷", "落日", "雾凇", "流光", "深海", "樱粉", "琥珀", "银河", "晴空"}
var tagPool = []string{"渐变", "4k", "简约", "治愈", "夜景", "色彩", "梦幻", "清新", "暗色", "横屏", "竖屏"}

func main() {
	log := logging.New()
	if err := run(context.Background(), log); err != nil {
		log.Error("seed failed", "err", err)
		os.Exit(1)
	}
}

func env(k, def string) string {
	if v := strings.TrimSpace(os.Getenv(k)); v != "" {
		return v
	}
	return def
}

func run(ctx context.Context, log *slog.Logger) error {
	cfg, err := config.Load()
	if err != nil {
		return err
	}
	if cfg.Env == "production" && os.Getenv("SEED_ALLOW_PRODUCTION") != "true" {
		return fmt.Errorf("refusing to seed demo data with APP_ENV=production (set SEED_ALLOW_PRODUCTION=true to override)")
	}
	pool, err := db.Open(ctx, cfg.DatabaseURL)
	if err != nil {
		return err
	}
	defer pool.Close()
	if err := db.Migrate(ctx, pool, log); err != nil {
		return err
	}
	store, err := server.NewStore(ctx, cfg)
	if err != nil {
		return err
	}

	catIDs := map[string]string{}
	for i, c := range categories {
		var id string
		if err := pool.QueryRow(ctx, `INSERT INTO categories (slug, name, sort) VALUES ($1, $2, $3)
			ON CONFLICT (slug) DO UPDATE SET name = categories.name RETURNING id`, c.slug, c.name, i*10).Scan(&id); err != nil {
			return fmt.Errorf("category %s: %w", c.slug, err)
		}
		catIDs[c.slug] = id
	}
	log.Info("categories ready", "count", len(categories))

	adminEmail := strings.ToLower(env("SEED_ADMIN_EMAIL", "admin@example.com"))
	adminPassword := env("SEED_ADMIN_PASSWORD", "admin12345")
	creatorPassword := env("SEED_CREATOR_PASSWORD", "demo12345")
	if _, err := upsertUser(ctx, pool, adminEmail, adminPassword, "演示管理员", "", "admin"); err != nil {
		return err
	}
	var creatorIDs []string
	for _, c := range creators {
		id, err := upsertUser(ctx, pool, c.email, creatorPassword, c.name, c.bio, "user")
		if err != nil {
			return err
		}
		creatorIDs = append(creatorIDs, id)
	}

	var existing int
	if err := pool.QueryRow(ctx, `SELECT count(*) FROM wallpapers WHERE creator_id = ANY($1::uuid[])`, creatorIDs).Scan(&existing); err != nil {
		return err
	}
	if existing > 0 {
		log.Info("demo wallpapers already exist; skipping", "count", existing)
		printSummary(adminEmail, adminPassword, creatorPassword)
		return nil
	}

	rng := rand.New(rand.NewPCG(42, 2026))
	tiers := cfg.Catalog.Tiers
	const total = 30
	ids := make([]string, 0, total)
	for i := 0; i < total; i++ {
		kind := []string{"static", "static", "static", "live", "dynamic"}[i%5]
		access := []string{"free", "free", "membership", "free", "paid", "membership"}[i%6]
		var tier *string
		if access == "paid" && len(tiers) > 0 {
			tier = &tiers[i%len(tiers)].ID
		}
		portrait := i%2 == 0
		w, h := 1920, 1080
		if portrait {
			w, h = 1080, 1920
		}
		cat := categories[i%len(categories)]
		title := fmt.Sprintf("%s · %s %02d", titleWords[i%len(titleWords)], cat.name, i+1)
		desc := "演示内容（seed 生成的渐变图）。"
		switch kind {
		case "live":
			desc = "演示内容：动态壁纸占位图，仅包含静态图片，没有视频。"
		case "dynamic":
			desc = "演示内容：随时间变化壁纸的占位图，仅包含一张静态 PNG，不是 HEIC。"
		}
		tags := []string{"演示", tagPool[i%len(tagPool)], tagPool[(i*7+3)%len(tagPool)]}
		if portrait {
			tags = append(tags, "竖屏")
		} else {
			tags = append(tags, "横屏")
		}

		img := gradient(rng, w, h)
		creator := creatorIDs[i%len(creatorIDs)]
		prefix := fmt.Sprintf("seed/%s/%02d-", creator, i)
		origKey, origSize, err := putPNG(ctx, store, prefix+"original.png", img)
		if err != nil {
			return err
		}
		pw, ph := w/2, h/2
		prevKey, prevSize, err := putPNG(ctx, store, prefix+"preview.png", resize(img, pw, ph))
		if err != nil {
			return err
		}
		tw, th := 360, 640
		if !portrait {
			tw, th = 640, 360
		}
		thumbKey, thumbSize, err := putPNG(ctx, store, prefix+"thumbnail.png", resize(img, tw, th))
		if err != nil {
			return err
		}

		var id string
		err = pgx.BeginFunc(ctx, pool, func(tx pgx.Tx) error {
			err := tx.QueryRow(ctx, `INSERT INTO wallpapers
				(creator_id, title, description, kind, status, access, price_tier, width, height, category_id,
				 approved_at, created_at)
				VALUES ($1, $2, $3, $4, 'approved', $5, $6, $7, $8, $9,
				 now() - make_interval(hours => $10), now() - make_interval(hours => $10))
				RETURNING id`,
				creator, title, desc, kind, access, tier, w, h, catIDs[cat.slug], (total-i)*7).Scan(&id)
			if err != nil {
				return err
			}
			for _, a := range []struct {
				role, key string
				w, h      int
				size      int64
			}{
				{"original", origKey, w, h, origSize},
				{"preview", prevKey, pw, ph, prevSize},
				{"thumbnail", thumbKey, tw, th, thumbSize},
			} {
				if _, err := tx.Exec(ctx, `INSERT INTO wallpaper_assets (wallpaper_id, role, key, content_type, width, height, size_bytes)
					VALUES ($1, $2, $3, 'image/png', $4, $5, $6)`, id, a.role, a.key, a.w, a.h, a.size); err != nil {
					return err
				}
			}
			_, err = tx.Exec(ctx, `INSERT INTO wallpaper_tags (wallpaper_id, tag) SELECT $1, unnest($2::text[]) ON CONFLICT DO NOTHING`, id, tags)
			return err
		})
		if err != nil {
			return fmt.Errorf("wallpaper %d: %w", i, err)
		}
		ids = append(ids, id)
		log.Info("seeded wallpaper", "n", i+1, "title", title, "kind", kind, "access", access)
	}

	// Some engagement so popular/recommended differ from latest.
	for i, id := range ids {
		for j, u := range creatorIDs {
			if (i+j)%3 == 0 {
				if _, err := pool.Exec(ctx, `INSERT INTO likes (user_id, wallpaper_id) VALUES ($1, $2) ON CONFLICT DO NOTHING`, u, id); err != nil {
					return err
				}
			}
			if (i*j)%4 == 1 {
				if _, err := pool.Exec(ctx, `INSERT INTO favorites (user_id, wallpaper_id) VALUES ($1, $2) ON CONFLICT DO NOTHING`, u, id); err != nil {
					return err
				}
			}
		}
	}
	if _, err := pool.Exec(ctx, `UPDATE wallpapers w SET
		likes_count = (SELECT count(*) FROM likes l WHERE l.wallpaper_id = w.id),
		favorites_count = (SELECT count(*) FROM favorites f WHERE f.wallpaper_id = w.id),
		downloads_count = (abs(hashtext(w.id::text)) % 200)
		WHERE w.id = ANY($1::uuid[])`, ids); err != nil {
		return err
	}
	if _, err := pool.Exec(ctx, `INSERT INTO follows (follower_id, followee_id) VALUES ($1, $2), ($2, $3) ON CONFLICT DO NOTHING`,
		creatorIDs[0], creatorIDs[1], creatorIDs[2]); err != nil {
		return err
	}
	log.Info("demo content created", "wallpapers", len(ids))
	printSummary(adminEmail, adminPassword, creatorPassword)
	return nil
}

func printSummary(adminEmail, adminPassword, creatorPassword string) {
	fmt.Printf("\nSeed complete.\n  admin:    %s / %s  (console: /admin)\n", adminEmail, adminPassword)
	for _, c := range creators {
		fmt.Printf("  creator:  %s / %s\n", c.email, creatorPassword)
	}
}

func upsertUser(ctx context.Context, pool *pgxpool.Pool, email, password, name, bio, role string) (string, error) {
	hash, err := auth.HashPassword(password)
	if err != nil {
		return "", err
	}
	var id string
	err = pool.QueryRow(ctx, `INSERT INTO users (email, password_hash, display_name, bio, role) VALUES ($1, $2, $3, $4, $5)
		ON CONFLICT (email) DO UPDATE SET role = CASE WHEN EXCLUDED.role = 'admin' THEN 'admin' ELSE users.role END
		RETURNING id`, email, hash, name, bio, role).Scan(&id)
	if err != nil {
		return "", fmt.Errorf("user %s: %w", email, err)
	}
	return id, nil
}

func putPNG(ctx context.Context, store storage.Store, key string, img image.Image) (string, int64, error) {
	var buf bytes.Buffer
	enc := png.Encoder{CompressionLevel: png.BestCompression}
	if err := enc.Encode(&buf, img); err != nil {
		return "", 0, err
	}
	size := int64(buf.Len())
	if err := store.Put(ctx, key, &buf, size, "image/png"); err != nil {
		return "", 0, fmt.Errorf("store %s: %w", key, err)
	}
	return key, size, nil
}

// resize downsamples with a box filter (good enough for gradients).
func resize(src *image.RGBA, w, h int) image.Image {
	dst := image.NewRGBA(image.Rect(0, 0, w, h))
	sb := src.Bounds()
	for y := 0; y < h; y++ {
		y0, y1 := y*sb.Dy()/h, max((y+1)*sb.Dy()/h, y*sb.Dy()/h+1)
		for x := 0; x < w; x++ {
			x0, x1 := x*sb.Dx()/w, max((x+1)*sb.Dx()/w, x*sb.Dx()/w+1)
			var r, g, b, n int
			for sy := y0; sy < y1; sy++ {
				for sx := x0; sx < x1; sx++ {
					c := src.RGBAAt(sx, sy)
					r, g, b, n = r+int(c.R), g+int(c.G), b+int(c.B), n+1
				}
			}
			dst.SetRGBA(x, y, color.RGBA{uint8(r / n), uint8(g / n), uint8(b / n), 255})
		}
	}
	return dst
}

// gradient draws a diagonal two-colour gradient with a few soft glows. The
// colours are quantized slightly so the PNGs stay reasonably small.
func gradient(rng *rand.Rand, w, h int) *image.RGBA {
	c1 := hsv(rng.Float64()*360, 0.55+rng.Float64()*0.35, 0.75+rng.Float64()*0.25)
	c2 := hsv(math.Mod(rng.Float64()*360+120, 360), 0.6+rng.Float64()*0.35, 0.35+rng.Float64()*0.4)
	type glow struct{ x, y, r, s float64 }
	glows := make([]glow, 3)
	for i := range glows {
		glows[i] = glow{rng.Float64() * float64(w), rng.Float64() * float64(h), (0.15 + rng.Float64()*0.3) * float64(max(w, h)), 0.25 + rng.Float64()*0.3}
	}
	img := image.NewRGBA(image.Rect(0, 0, w, h))
	angle := rng.Float64() * math.Pi
	dx, dy := math.Cos(angle), math.Sin(angle)
	diag := math.Abs(dx)*float64(w) + math.Abs(dy)*float64(h)
	for y := 0; y < h; y++ {
		for x := 0; x < w; x++ {
			t := (float64(x)*dx + float64(y)*dy) / diag
			t = math.Mod(t+1, 1)
			r := lerp(c1[0], c2[0], t)
			g := lerp(c1[1], c2[1], t)
			b := lerp(c1[2], c2[2], t)
			for _, gl := range glows {
				d := math.Hypot(float64(x)-gl.x, float64(y)-gl.y) / gl.r
				if d < 1 {
					k := (1 - d) * (1 - d) * gl.s
					r, g, b = r+(1-r)*k, g+(1-g)*k, b+(1-b)*k
				}
			}
			img.SetRGBA(x, y, color.RGBA{q(r), q(g), q(b), 255})
		}
	}
	return img
}

func q(v float64) uint8 {
	n := int(math.Round(v*255)) &^ 3
	return uint8(min(max(n, 0), 255))
}

func lerp(a, b, t float64) float64 { return a + (b-a)*t }

func hsv(h, s, v float64) [3]float64 {
	c := v * s
	x := c * (1 - math.Abs(math.Mod(h/60, 2)-1))
	m := v - c
	var r, g, b float64
	switch {
	case h < 60:
		r, g, b = c, x, 0
	case h < 120:
		r, g, b = x, c, 0
	case h < 180:
		r, g, b = 0, c, x
	case h < 240:
		r, g, b = 0, x, c
	case h < 300:
		r, g, b = x, 0, c
	default:
		r, g, b = c, 0, x
	}
	return [3]float64{r + m, g + m, b + m}
}
