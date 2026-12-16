package api

import (
	"context"
	"crypto/hmac"
	"errors"
	"net/http"
	"net/mail"
	"regexp"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/jackc/pgx/v5"

	"github.com/tempforAI/wallpaper/backend/internal/auth"
	"github.com/tempforAI/wallpaper/backend/internal/core"
	"github.com/tempforAI/wallpaper/backend/internal/db"
	"github.com/tempforAI/wallpaper/backend/internal/httpx"
)

// AuthResponse is returned by every sign-in endpoint.
type AuthResponse struct {
	AccessToken  string  `json:"access_token"`
	RefreshToken string  `json:"refresh_token"`
	ExpiresIn    int     `json:"expires_in"`
	User         core.Me `json:"user"`
}

const (
	codeTTL         = 5 * time.Minute
	codeMaxAttempts = 5
	codeResendAfter = 60 * time.Second
)

var (
	phonePattern   = regexp.MustCompile(`^\+[1-9][0-9]{6,14}$`)
	codePattern    = regexp.MustCompile(`^[0-9]{6}$`)
	errInvalidCode = httpx.Errorf(http.StatusBadRequest, "invalid_code", "the code is wrong or has expired")
	errBadLogin    = httpx.Errorf(http.StatusUnauthorized, "unauthorized", "invalid email or password")
)

func normalizeEmail(raw string) (string, error) {
	e := strings.ToLower(strings.TrimSpace(raw))
	addr, err := mail.ParseAddress(e)
	if err != nil || addr.Address != e || len(e) > 254 || !strings.Contains(e[strings.IndexByte(e, '@'):], ".") {
		return "", httpx.BadRequest("a valid email address is required")
	}
	return e, nil
}

func validatePassword(pw string) error {
	if len(pw) < 8 {
		return httpx.BadRequest("password must be at least 8 characters")
	}
	if len(pw) > 72 { // bcrypt limit
		return httpx.BadRequest("password must be at most 72 bytes")
	}
	return nil
}

func cleanDisplayName(name string) (string, error) {
	name = strings.TrimSpace(name)
	n := utf8.RuneCountInString(name)
	if n == 0 || n > 30 {
		return "", httpx.BadRequest("display_name must be 1-30 characters")
	}
	return name, nil
}

// issue creates an access token and a new refresh token (new family unless
// family is given) and renders the AuthResponse.
func (s *Server) issue(ctx context.Context, q db.Querier, u *core.User, family string) (*AuthResponse, error) {
	if u.BannedAt != nil {
		return nil, errBanned
	}
	now := s.Svc.Now()
	access, err := s.Tokens.Issue(u.ID, now)
	if err != nil {
		return nil, err
	}
	refresh := auth.RandomToken(32)
	if _, err := q.Exec(ctx, `INSERT INTO refresh_tokens (user_id, family_id, token_hash, expires_at)
		VALUES ($1, COALESCE(NULLIF($2, '')::uuid, gen_random_uuid()), $3, $4)`,
		u.ID, family, auth.HashToken(refresh), now.Add(s.Cfg.RefreshTokenTTL)); err != nil {
		return nil, err
	}
	return &AuthResponse{
		AccessToken: access, RefreshToken: refresh, ExpiresIn: int(s.Tokens.TTL.Seconds()),
		User: s.Svc.MeView(ctx, u),
	}, nil
}

// promoteIfAdmin grants the admin role to emails listed in ADMIN_EMAILS.
func (s *Server) promoteIfAdmin(ctx context.Context, u *core.User) error {
	if u.Role == "admin" || u.Email == nil || !s.Cfg.IsAdminEmail(*u.Email) {
		return nil
	}
	if _, err := s.DB.Exec(ctx, `UPDATE users SET role = 'admin', updated_at = now() WHERE id = $1`, u.ID); err != nil {
		return err
	}
	u.Role = "admin"
	return nil
}

func (s *Server) registerEmail(w http.ResponseWriter, r *http.Request) error {
	var in struct {
		Email       string `json:"email"`
		Password    string `json:"password"`
		DisplayName string `json:"display_name"`
	}
	if err := decode(w, r, &in); err != nil {
		return err
	}
	if err := s.limit(r, "register", 20, time.Hour); err != nil {
		return err
	}
	email, err := normalizeEmail(in.Email)
	if err != nil {
		return err
	}
	if err := validatePassword(in.Password); err != nil {
		return err
	}
	if strings.TrimSpace(in.DisplayName) == "" {
		in.DisplayName = email[:strings.IndexByte(email, '@')]
	}
	name, err := cleanDisplayName(in.DisplayName)
	if err != nil {
		return err
	}
	hash, err := auth.HashPassword(in.Password)
	if err != nil {
		return err
	}
	role := "user"
	if s.Cfg.IsAdminEmail(email) {
		role = "admin"
	}
	var resp *AuthResponse
	err = s.Svc.InTx(r.Context(), func(tx pgx.Tx) error {
		u, err := core.ScanUser(tx.QueryRow(r.Context(), `INSERT INTO users (email, password_hash, display_name, role)
			VALUES ($1, $2, $3, $4) RETURNING `+core.UserColumns, email, hash, name, role))
		if err != nil {
			return err
		}
		resp, err = s.issue(r.Context(), tx, u, "")
		return err
	})
	if db.IsUniqueViolation(err) {
		return httpx.Conflict("an account with this email already exists")
	}
	if err != nil {
		return err
	}
	return created(w, resp)
}

func (s *Server) loginEmail(w http.ResponseWriter, r *http.Request) error {
	var in struct {
		Email    string `json:"email"`
		Password string `json:"password"`
	}
	if err := decode(w, r, &in); err != nil {
		return err
	}
	email := strings.ToLower(strings.TrimSpace(in.Email))
	if err := s.limit(r, "login", 30, 10*time.Minute); err != nil {
		return err
	}
	if !s.Limiter.Allow("login-email:"+email, 10, 10*time.Minute) {
		return httpx.ErrRateLimited
	}
	u, err := core.ScanUser(s.DB.QueryRow(r.Context(), `SELECT `+core.UserColumns+` FROM users WHERE email = $1`, email))
	if err != nil && !core.IsNoRows(err) {
		return err
	}
	hash := ""
	if u != nil && u.PasswordHash != nil {
		hash = *u.PasswordHash
	}
	if !auth.CheckPassword(hash, in.Password) {
		return errBadLogin
	}
	if err := s.promoteIfAdmin(r.Context(), u); err != nil {
		return err
	}
	resp, err := s.issue(r.Context(), s.DB, u, "")
	if err != nil {
		return err
	}
	return ok(w, resp)
}

func (s *Server) sendCode(w http.ResponseWriter, r *http.Request) error {
	var in struct {
		Phone string `json:"phone"`
	}
	if err := decode(w, r, &in); err != nil {
		return err
	}
	phone := strings.TrimSpace(in.Phone)
	if !phonePattern.MatchString(phone) {
		return httpx.BadRequest("phone must be in E.164 format, e.g. +8613800000000")
	}
	if err := s.limit(r, "send-code", s.Cfg.SMSIPHourly, time.Hour); err != nil {
		return err
	}
	code := auth.RandomDigits(6)
	var retryAfter time.Duration
	err := s.Svc.InTx(r.Context(), func(tx pgx.Tx) error {
		// Serialize sends per phone.
		if _, err := tx.Exec(r.Context(), `SELECT pg_advisory_xact_lock(hashtext('sms:' || $1))`, phone); err != nil {
			return err
		}
		var last *time.Time
		var today int
		if err := tx.QueryRow(r.Context(), `SELECT max(created_at), count(*) FILTER (WHERE created_at > now() - interval '24 hours')
			FROM sms_codes WHERE phone = $1`, phone).Scan(&last, &today); err != nil {
			return err
		}
		if last != nil {
			if wait := codeResendAfter - s.Svc.Now().Sub(*last); wait > 0 {
				retryAfter = wait
				return httpx.ErrRateLimited
			}
		}
		if today >= s.Cfg.SMSDailyCap {
			retryAfter = 24 * time.Hour
			return httpx.Errorf(http.StatusTooManyRequests, "rate_limited", "daily SMS limit reached for this number")
		}
		// Older codes become invalid once a new one is sent.
		if _, err := tx.Exec(r.Context(), `UPDATE sms_codes SET consumed_at = now() WHERE phone = $1 AND consumed_at IS NULL`, phone); err != nil {
			return err
		}
		if _, err := tx.Exec(r.Context(), `INSERT INTO sms_codes (phone, code_hash, expires_at, ip) VALUES ($1, $2, $3, $4)`,
			phone, auth.CodeHash(s.Cfg.JWTSecret, phone, code), s.Svc.Now().Add(codeTTL),
			httpx.ClientIP(r, s.Cfg.TrustProxyHeaders)); err != nil {
			return err
		}
		// Send inside the transaction: if the provider fails, the code is not stored.
		if err := s.SMS.SendCode(r.Context(), phone, code); err != nil {
			httpx.Logger(r.Context()).Error("sms send failed", "err", err)
			return httpx.Errorf(http.StatusServiceUnavailable, "sms_unavailable", "could not send the SMS, try again later")
		}
		return nil
	})
	if retryAfter > 0 {
		w.Header().Set("Retry-After", strconv.Itoa(int(retryAfter.Seconds()+0.999)))
	}
	if err != nil {
		return err
	}
	return ok(w, map[string]any{"sent": true, "retry_after": int(codeResendAfter.Seconds())})
}

// consumeCode verifies a phone code. Failed attempts are counted even though
// the request fails.
func (s *Server) consumeCode(ctx context.Context, phone, code string) error {
	if !phonePattern.MatchString(phone) {
		return httpx.BadRequest("phone must be in E.164 format")
	}
	if !codePattern.MatchString(code) {
		return errInvalidCode
	}
	var result error
	err := s.Svc.InTx(ctx, func(tx pgx.Tx) error {
		var id string
		var hash []byte
		var attempts int
		err := tx.QueryRow(ctx, `SELECT id, code_hash, attempts FROM sms_codes
			WHERE phone = $1 AND consumed_at IS NULL AND expires_at > now()
			ORDER BY created_at DESC LIMIT 1 FOR UPDATE`, phone).Scan(&id, &hash, &attempts)
		if core.IsNoRows(err) {
			result = errInvalidCode
			return nil
		}
		if err != nil {
			return err
		}
		if attempts >= codeMaxAttempts {
			result = httpx.Errorf(http.StatusBadRequest, "invalid_code", "too many attempts, request a new code")
			return nil
		}
		if !hmac.Equal(hash, auth.CodeHash(s.Cfg.JWTSecret, phone, code)) {
			result = errInvalidCode
			_, err := tx.Exec(ctx, `UPDATE sms_codes SET attempts = attempts + 1 WHERE id = $1`, id)
			return err
		}
		_, err = tx.Exec(ctx, `UPDATE sms_codes SET consumed_at = now() WHERE id = $1`, id)
		return err
	})
	if err != nil {
		return err
	}
	return result
}

func (s *Server) verifyPhone(w http.ResponseWriter, r *http.Request) error {
	var in struct {
		Phone string `json:"phone"`
		Code  string `json:"code"`
	}
	if err := decode(w, r, &in); err != nil {
		return err
	}
	if err := s.limit(r, "verify-code", 30, 10*time.Minute); err != nil {
		return err
	}
	phone := strings.TrimSpace(in.Phone)
	if err := s.consumeCode(r.Context(), phone, strings.TrimSpace(in.Code)); err != nil {
		return err
	}
	name := "用户" + phone[len(phone)-4:]
	var resp *AuthResponse
	err := s.Svc.InTx(r.Context(), func(tx pgx.Tx) error {
		u, err := core.ScanUser(tx.QueryRow(r.Context(), `
			WITH ins AS (
				INSERT INTO users (phone, display_name) VALUES ($1, $2)
				ON CONFLICT (phone) DO NOTHING RETURNING `+core.UserColumns+`)
			SELECT `+core.UserColumns+` FROM ins
			UNION ALL SELECT `+core.UserColumns+` FROM users WHERE phone = $1
			LIMIT 1`, phone, name))
		if err != nil {
			return err
		}
		resp, err = s.issue(r.Context(), tx, u, "")
		return err
	})
	if err != nil {
		return err
	}
	return ok(w, resp)
}

func (s *Server) verifyApple(ctx context.Context, token string) (*auth.AppleIdentity, error) {
	if strings.TrimSpace(token) == "" {
		return nil, httpx.BadRequest("identity_token is required")
	}
	id, err := s.AppleID.Verify(ctx, token)
	if err != nil {
		if errors.Is(err, auth.ErrAppleToken) {
			return nil, httpx.Errorf(http.StatusUnauthorized, "unauthorized", "invalid Apple identity token")
		}
		return nil, err
	}
	return id, nil
}

func (s *Server) signInWithApple(w http.ResponseWriter, r *http.Request) error {
	var in struct {
		IdentityToken string  `json:"identity_token"`
		DisplayName   *string `json:"display_name"`
	}
	if err := decode(w, r, &in); err != nil {
		return err
	}
	if err := s.limit(r, "apple", 30, 10*time.Minute); err != nil {
		return err
	}
	ident, err := s.verifyApple(r.Context(), in.IdentityToken)
	if err != nil {
		return err
	}
	name := "Apple用户"
	if in.DisplayName != nil && strings.TrimSpace(*in.DisplayName) != "" {
		if name, err = cleanDisplayName(*in.DisplayName); err != nil {
			return err
		}
	}
	var email *string
	if ident.Email != "" && ident.EmailVerified {
		e := strings.ToLower(ident.Email)
		email = &e
	}
	var resp *AuthResponse
	err = s.Svc.InTx(r.Context(), func(tx pgx.Tx) error {
		u, err := core.ScanUser(tx.QueryRow(r.Context(), `SELECT `+core.UserColumns+` FROM users WHERE apple_sub = $1`, ident.Subject))
		if core.IsNoRows(err) {
			// The email is stored only if no other account uses it; accounts
			// are never merged automatically.
			u, err = core.ScanUser(tx.QueryRow(r.Context(), `
				WITH ins AS (
					INSERT INTO users (apple_sub, display_name, email)
					VALUES ($1, $2, CASE WHEN EXISTS (SELECT 1 FROM users WHERE email = $3) THEN NULL ELSE $3 END)
					ON CONFLICT (apple_sub) DO NOTHING RETURNING `+core.UserColumns+`)
				SELECT `+core.UserColumns+` FROM ins
				UNION ALL SELECT `+core.UserColumns+` FROM users WHERE apple_sub = $1
				LIMIT 1`, ident.Subject, name, email))
		}
		if err != nil {
			return err
		}
		if err := s.promoteIfAdmin(r.Context(), u); err != nil {
			return err
		}
		resp, err = s.issue(r.Context(), tx, u, "")
		return err
	})
	if err != nil {
		return err
	}
	return ok(w, resp)
}

func (s *Server) refresh(w http.ResponseWriter, r *http.Request) error {
	var in struct {
		RefreshToken string `json:"refresh_token"`
	}
	if err := decode(w, r, &in); err != nil {
		return err
	}
	if err := s.limit(r, "refresh", 120, 10*time.Minute); err != nil {
		return err
	}
	invalid := httpx.Errorf(http.StatusUnauthorized, "unauthorized", "invalid refresh token")
	if in.RefreshToken == "" {
		return invalid
	}
	var resp *AuthResponse
	var result error
	err := s.Svc.InTx(r.Context(), func(tx pgx.Tx) error {
		var id, userID, family string
		var expires time.Time
		var revoked *time.Time
		err := tx.QueryRow(r.Context(), `SELECT id, user_id, family_id, expires_at, revoked_at FROM refresh_tokens
			WHERE token_hash = $1 FOR UPDATE`, auth.HashToken(in.RefreshToken)).Scan(&id, &userID, &family, &expires, &revoked)
		if core.IsNoRows(err) {
			result = invalid
			return nil
		}
		if err != nil {
			return err
		}
		if revoked != nil {
			// Reuse of a rotated token: assume theft and revoke the whole family.
			result = invalid
			_, err := tx.Exec(r.Context(), `UPDATE refresh_tokens SET revoked_at = now() WHERE family_id = $1 AND revoked_at IS NULL`, family)
			return err
		}
		if !expires.After(s.Svc.Now()) {
			result = invalid
			return nil
		}
		if _, err := tx.Exec(r.Context(), `UPDATE refresh_tokens SET revoked_at = now() WHERE id = $1`, id); err != nil {
			return err
		}
		u, err := s.Svc.GetUser(r.Context(), tx, userID)
		if err != nil {
			return err
		}
		if u.BannedAt != nil {
			result = errBanned
			return nil
		}
		resp, err = s.issue(r.Context(), tx, u, family)
		return err
	})
	if err != nil {
		return err
	}
	if result != nil {
		return result
	}
	return ok(w, resp)
}

func (s *Server) logout(w http.ResponseWriter, r *http.Request) error {
	var in struct {
		RefreshToken string `json:"refresh_token"`
	}
	if err := decode(w, r, &in); err != nil {
		return err
	}
	if in.RefreshToken != "" {
		if _, err := s.DB.Exec(r.Context(), `UPDATE refresh_tokens SET revoked_at = now()
			WHERE token_hash = $1 AND revoked_at IS NULL`, auth.HashToken(in.RefreshToken)); err != nil {
			return err
		}
	}
	return noContent(w)
}
