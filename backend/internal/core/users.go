package core

import (
	"context"
	"time"

	"github.com/tempforAI/wallpaper/backend/internal/db"
	"github.com/tempforAI/wallpaper/backend/internal/httpx"
)

// User is a users row (never serialized directly).
type User struct {
	ID                  string
	Email               *string
	PasswordHash        *string
	Phone               *string
	AppleSub            *string
	DisplayName         string
	Bio                 string
	AvatarKey           *string
	Role                string
	BannedAt            *time.Time
	MembershipExpiresAt *time.Time
	MembershipProductID *string
	CreatedAt           time.Time
}

// UserColumns is the column list matching ScanUser.
const UserColumns = `id, email, password_hash, phone, apple_sub, display_name, bio, avatar_key, role,
	banned_at, membership_expires_at, membership_product_id, created_at`

type scanner interface{ Scan(dest ...any) error }

// ScanUser scans a row selected with UserColumns.
func ScanUser(row scanner) (*User, error) {
	var u User
	err := row.Scan(&u.ID, &u.Email, &u.PasswordHash, &u.Phone, &u.AppleSub, &u.DisplayName, &u.Bio,
		&u.AvatarKey, &u.Role, &u.BannedAt, &u.MembershipExpiresAt, &u.MembershipProductID, &u.CreatedAt)
	if err != nil {
		return nil, err
	}
	return &u, nil
}

// GetUser loads a user by id; returns a not_found error when missing.
func (s *Service) GetUser(ctx context.Context, q db.Querier, id string) (*User, error) {
	u, err := ScanUser(q.QueryRow(ctx, `SELECT `+UserColumns+` FROM users WHERE id = $1`, id))
	if IsNoRows(err) {
		return nil, httpx.NotFound("user")
	}
	return u, err
}

// MemberActive reports whether the user's membership is active at now.
func (u *User) MemberActive(now time.Time) bool {
	return u.MembershipExpiresAt != nil && u.MembershipExpiresAt.After(now)
}

// UserSummary is the public summary of a user.
type UserSummary struct {
	ID          string  `json:"id"`
	DisplayName string  `json:"display_name"`
	AvatarURL   *string `json:"avatar_url"`
}

// Membership is the membership block of Me.
type Membership struct {
	Active    bool       `json:"active"`
	ExpiresAt *time.Time `json:"expires_at"`
	ProductID *string    `json:"product_id"`
}

// Me is the private view of the authenticated user.
type Me struct {
	ID          string     `json:"id"`
	DisplayName string     `json:"display_name"`
	AvatarURL   *string    `json:"avatar_url"`
	Bio         string     `json:"bio"`
	Email       *string    `json:"email"`
	Phone       *string    `json:"phone"`
	HasApple    bool       `json:"has_apple"`
	Role        string     `json:"role"`
	Membership  Membership `json:"membership"`
	CreatedAt   time.Time  `json:"created_at"`
}

// MeView renders the Me object.
func (s *Service) MeView(ctx context.Context, u *User) Me {
	return Me{
		ID: u.ID, DisplayName: u.DisplayName, AvatarURL: s.displayURL(ctx, u.AvatarKey), Bio: u.Bio,
		Email: u.Email, Phone: u.Phone, HasApple: u.AppleSub != nil, Role: u.Role,
		Membership: Membership{
			Active: u.MemberActive(s.Now()), ExpiresAt: u.MembershipExpiresAt, ProductID: u.MembershipProductID,
		},
		CreatedAt: u.CreatedAt,
	}
}

// Summary renders a UserSummary from its parts.
func (s *Service) Summary(ctx context.Context, id, name string, avatarKey *string) UserSummary {
	return UserSummary{ID: id, DisplayName: name, AvatarURL: s.displayURL(ctx, avatarKey)}
}

// UserProfile is the public profile with stats.
type UserProfile struct {
	ID          string       `json:"id"`
	DisplayName string       `json:"display_name"`
	AvatarURL   *string      `json:"avatar_url"`
	Bio         string       `json:"bio"`
	Stats       ProfileStats `json:"stats"`
	Viewer      ProfileView  `json:"viewer"`
	CreatedAt   time.Time    `json:"created_at"`
}

// ProfileStats are aggregated counts for a profile.
type ProfileStats struct {
	Followers     int64 `json:"followers"`
	Following     int64 `json:"following"`
	Wallpapers    int64 `json:"wallpapers"`
	LikesReceived int64 `json:"likes_received"`
}

// ProfileView holds viewer-specific profile flags.
type ProfileView struct {
	Following bool `json:"following"`
	IsSelf    bool `json:"is_self"`
}

// ProfileSelect returns the select list for profiles; the FROM clause must
// alias users as u. viewer is the placeholder of the viewer id.
func ProfileSelect(viewer string) string {
	return `u.id, u.display_name, u.avatar_key, u.bio, u.created_at,
		(SELECT count(*) FROM follows f WHERE f.followee_id = u.id),
		(SELECT count(*) FROM follows f WHERE f.follower_id = u.id),
		(SELECT count(*) FROM wallpapers w WHERE w.creator_id = u.id AND w.status = 'approved'),
		(SELECT COALESCE(sum(w.likes_count), 0) FROM wallpapers w WHERE w.creator_id = u.id AND w.status = 'approved'),
		EXISTS (SELECT 1 FROM follows f WHERE f.followee_id = u.id AND f.follower_id = ` + viewer + `::uuid)`
}

// ScanProfile scans a row selected with ProfileSelect.
func (s *Service) ScanProfile(ctx context.Context, row scanner, viewer *Viewer) (UserProfile, error) {
	var p UserProfile
	var avatar *string
	err := row.Scan(&p.ID, &p.DisplayName, &avatar, &p.Bio, &p.CreatedAt,
		&p.Stats.Followers, &p.Stats.Following, &p.Stats.Wallpapers, &p.Stats.LikesReceived, &p.Viewer.Following)
	if err != nil {
		return p, err
	}
	p.AvatarURL = s.displayURL(ctx, avatar)
	p.Viewer.IsSelf = viewer != nil && viewer.ID == p.ID
	return p, nil
}
