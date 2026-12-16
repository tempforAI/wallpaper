package api_test

import (
	"bytes"
	"net/http"
	"testing"
	"time"

	"github.com/golang-jwt/jwt/v5"

	"github.com/tempforAI/wallpaper/backend/internal/testutil"
)

func TestEmailAuthFlow(t *testing.T) {
	e := testutil.NewEnv(t, nil)

	r := e.Must(http.StatusCreated, "POST", "/v1/auth/email/register", "", map[string]string{
		"email": "Alice@Example.com", "password": "password123", "display_name": "Alice",
	})
	var auth struct {
		AccessToken  string `json:"access_token"`
		RefreshToken string `json:"refresh_token"`
		ExpiresIn    int    `json:"expires_in"`
		User         struct {
			ID         string  `json:"id"`
			Email      *string `json:"email"`
			Role       string  `json:"role"`
			Membership struct {
				Active bool `json:"active"`
			} `json:"membership"`
		} `json:"user"`
	}
	r.JSON(t, &auth)
	if auth.ExpiresIn != 3600 || auth.User.Email == nil || *auth.User.Email != "alice@example.com" || auth.User.Role != "user" {
		t.Fatalf("unexpected auth response: %s", r.Body)
	}
	if bytes.Contains(r.Body, []byte("password")) {
		t.Fatalf("response leaks password data: %s", r.Body)
	}

	// Duplicate email, short password, bad email.
	if r := e.Do("POST", "/v1/auth/email/register", "", map[string]string{"email": "alice@example.com", "password": "password123", "display_name": "A"}); r.Status != 409 || r.ErrorCode() != "conflict" {
		t.Fatalf("duplicate: %d %s", r.Status, r.Body)
	}
	if r := e.Do("POST", "/v1/auth/email/register", "", map[string]string{"email": "b@example.com", "password": "short", "display_name": "B"}); r.Status != 400 {
		t.Fatalf("short password: %d", r.Status)
	}
	if r := e.Do("POST", "/v1/auth/email/register", "", map[string]string{"email": "not-an-email", "password": "password123"}); r.Status != 400 {
		t.Fatalf("bad email: %d", r.Status)
	}

	// Login.
	if r := e.Do("POST", "/v1/auth/email/login", "", map[string]string{"email": "alice@example.com", "password": "wrong-pass"}); r.Status != 401 || r.ErrorCode() != "unauthorized" {
		t.Fatalf("wrong password: %d %s", r.Status, r.Body)
	}
	login := e.Must(200, "POST", "/v1/auth/email/login", "", map[string]string{"email": "ALICE@example.com", "password": "password123"}).Map(t)
	token := login["access_token"].(string)

	me := e.Must(200, "GET", "/v1/me", token, nil).Map(t)
	if me["id"] != auth.User.ID || me["has_apple"] != false {
		t.Fatalf("me: %v", me)
	}
	if r := e.Do("GET", "/v1/me", "", nil); r.Status != 401 || r.ErrorCode() != "unauthorized" {
		t.Fatalf("anonymous /me: %d", r.Status)
	}
	if r := e.Do("GET", "/v1/me", "garbage", nil); r.Status != 401 {
		t.Fatalf("bad token /me: %d", r.Status)
	}

	// Patch profile.
	p := e.Must(200, "PATCH", "/v1/me", token, map[string]any{"display_name": "Alice W", "bio": "hi"}).Map(t)
	if p["display_name"] != "Alice W" || p["bio"] != "hi" {
		t.Fatalf("patch: %v", p)
	}

	// Refresh rotation: the new token works, the old one is now revoked and
	// reusing it revokes the whole family.
	r1 := e.Must(200, "POST", "/v1/auth/refresh", "", map[string]string{"refresh_token": auth.RefreshToken}).Map(t)
	newRefresh := r1["refresh_token"].(string)
	if newRefresh == auth.RefreshToken {
		t.Fatal("refresh token not rotated")
	}
	if r := e.Do("POST", "/v1/auth/refresh", "", map[string]string{"refresh_token": auth.RefreshToken}); r.Status != 401 {
		t.Fatalf("reuse of rotated token: %d", r.Status)
	}
	if r := e.Do("POST", "/v1/auth/refresh", "", map[string]string{"refresh_token": newRefresh}); r.Status != 401 {
		t.Fatalf("family should be revoked after reuse: %d", r.Status)
	}

	// Logout revokes the refresh token.
	lr := login["refresh_token"].(string)
	e.Must(204, "POST", "/v1/auth/logout", "", map[string]string{"refresh_token": lr})
	if r := e.Do("POST", "/v1/auth/refresh", "", map[string]string{"refresh_token": lr}); r.Status != 401 {
		t.Fatalf("refresh after logout: %d", r.Status)
	}

	// Registering never grants admin rights, whatever the email.
	boss := e.Must(201, "POST", "/v1/auth/email/register", "", map[string]string{"email": "boss@example.com", "password": "password123", "display_name": "Boss"}).Map(t)
	if boss["user"].(map[string]any)["role"] != "user" {
		t.Fatalf("registration granted a role: %v", boss)
	}

	// Banned users get 403 everywhere.
	e.Exec(`UPDATE users SET banned_at = now() WHERE id = $1`, auth.User.ID)
	if r := e.Do("GET", "/v1/me", token, nil); r.Status != 403 || r.ErrorCode() != "forbidden" {
		t.Fatalf("banned /me: %d", r.Status)
	}
	if r := e.Do("POST", "/v1/auth/email/login", "", map[string]string{"email": "alice@example.com", "password": "password123"}); r.Status != 403 {
		t.Fatalf("banned login: %d", r.Status)
	}
}

func TestPhoneAuthFlow(t *testing.T) {
	e := testutil.NewEnv(t, nil)
	phone := "+8613800000001"

	if r := e.Do("POST", "/v1/auth/phone/send-code", "", map[string]string{"phone": "13800000001"}); r.Status != 400 {
		t.Fatalf("non E.164: %d", r.Status)
	}
	r := e.Must(200, "POST", "/v1/auth/phone/send-code", "", map[string]string{"phone": phone}).Map(t)
	if r["sent"] != true || r["retry_after"] != float64(60) {
		t.Fatalf("send-code: %v", r)
	}
	code := e.SMS.Last(phone)
	if len(code) != 6 {
		t.Fatalf("code not captured: %q", code)
	}
	// Codes are stored hashed.
	if n := testutil.Scalar[int](e, `SELECT count(*) FROM sms_codes WHERE phone = $1 AND code_hash = convert_to($2, 'UTF8')`, phone, code); n != 0 {
		t.Fatal("code stored in plain text")
	}
	// Resend within 60 s is rate limited.
	if r := e.Do("POST", "/v1/auth/phone/send-code", "", map[string]string{"phone": phone}); r.Status != 429 || r.ErrorCode() != "rate_limited" || r.Header.Get("Retry-After") == "" {
		t.Fatalf("resend: %d %s", r.Status, r.Body)
	}

	wrong := "000000"
	if code == wrong {
		wrong = "111111"
	}
	if r := e.Do("POST", "/v1/auth/phone/verify", "", map[string]string{"phone": phone, "code": wrong}); r.Status != 400 || r.ErrorCode() != "invalid_code" {
		t.Fatalf("wrong code: %d %s", r.Status, r.Body)
	}
	v := e.Must(200, "POST", "/v1/auth/phone/verify", "", map[string]string{"phone": phone, "code": code}).Map(t)
	user := v["user"].(map[string]any)
	if user["phone"] != phone {
		t.Fatalf("verify: %v", v)
	}
	// A code works only once.
	if r := e.Do("POST", "/v1/auth/phone/verify", "", map[string]string{"phone": phone, "code": code}); r.Status != 400 {
		t.Fatalf("reuse: %d", r.Status)
	}

	// Second login returns the same account.
	e.Exec(`UPDATE sms_codes SET created_at = created_at - interval '2 minutes'`)
	e.Must(200, "POST", "/v1/auth/phone/send-code", "", map[string]string{"phone": phone})
	v2 := e.Must(200, "POST", "/v1/auth/phone/verify", "", map[string]string{"phone": phone, "code": e.SMS.Last(phone)}).Map(t)
	if v2["user"].(map[string]any)["id"] != user["id"] {
		t.Fatal("second phone login created a new account")
	}

	// Max 5 attempts: even the right code fails afterwards.
	e.Exec(`UPDATE sms_codes SET created_at = created_at - interval '2 minutes'`)
	e.Must(200, "POST", "/v1/auth/phone/send-code", "", map[string]string{"phone": phone})
	good := e.SMS.Last(phone)
	bad := "123456"
	if good == bad {
		bad = "654321"
	}
	for i := 0; i < 5; i++ {
		e.Must(400, "POST", "/v1/auth/phone/verify", "", map[string]string{"phone": phone, "code": bad})
	}
	if r := e.Do("POST", "/v1/auth/phone/verify", "", map[string]string{"phone": phone, "code": good}); r.Status != 400 {
		t.Fatalf("after 5 failed attempts: %d", r.Status)
	}

	// Expired codes are rejected.
	e.Exec(`UPDATE sms_codes SET created_at = created_at - interval '2 minutes'`)
	e.Must(200, "POST", "/v1/auth/phone/send-code", "", map[string]string{"phone": phone})
	e.Exec(`UPDATE sms_codes SET expires_at = now() - interval '1 second' WHERE consumed_at IS NULL`)
	if r := e.Do("POST", "/v1/auth/phone/verify", "", map[string]string{"phone": phone, "code": e.SMS.Last(phone)}); r.Status != 400 {
		t.Fatalf("expired code: %d", r.Status)
	}

	// Daily cap.
	e.Exec(`UPDATE sms_codes SET created_at = now() - interval '2 minutes'`)
	e.Exec(`INSERT INTO sms_codes (phone, code_hash, expires_at, created_at)
		SELECT $1, '\x00', now(), now() - interval '3 minutes' FROM generate_series(1, 10)`, phone)
	if r := e.Do("POST", "/v1/auth/phone/send-code", "", map[string]string{"phone": phone}); r.Status != 429 {
		t.Fatalf("daily cap: %d", r.Status)
	}

	// Link a phone to an email account.
	alice := e.Register("alice@example.com", "Alice")
	other := "+8613800000002"
	e.Must(200, "POST", "/v1/auth/phone/send-code", "", map[string]string{"phone": other})
	me := e.Must(200, "POST", "/v1/me/link/phone", alice.Token, map[string]string{"phone": other, "code": e.SMS.Last(other)}).Map(t)
	if me["phone"] != other {
		t.Fatalf("link phone: %v", me)
	}
	// Linking a phone owned by another account conflicts.
	e.Exec(`DELETE FROM sms_codes`)
	e.Must(200, "POST", "/v1/auth/phone/send-code", "", map[string]string{"phone": phone})
	if r := e.Do("POST", "/v1/me/link/phone", alice.Token, map[string]string{"phone": phone, "code": e.SMS.Last(phone)}); r.Status != 409 {
		t.Fatalf("link taken phone: %d", r.Status)
	}
}

func TestSignInWithApple(t *testing.T) {
	e := testutil.NewEnv(t, nil)
	tok := e.AppleID.Token(t, "apple-sub-1", testutil.BundleID, "a1@privaterelay.appleid.com")

	r := e.Must(200, "POST", "/v1/auth/apple", "", map[string]any{"identity_token": tok, "display_name": "果果"}).Map(t)
	user := r["user"].(map[string]any)
	if user["has_apple"] != true || user["display_name"] != "果果" || user["email"] != "a1@privaterelay.appleid.com" {
		t.Fatalf("apple sign-in: %v", r)
	}
	again := e.Must(200, "POST", "/v1/auth/apple", "", map[string]any{"identity_token": tok}).Map(t)
	if again["user"].(map[string]any)["id"] != user["id"] {
		t.Fatal("second Apple sign-in created a new account")
	}

	// Wrong audience, wrong issuer, expired, wrong key.
	bad := []string{
		e.AppleID.Token(t, "apple-sub-2", "com.other.app", ""),
		e.AppleID.TokenWith(t, jwt.MapClaims{"iss": "https://evil.example", "aud": testutil.BundleID, "sub": "x",
			"exp": time.Now().Add(time.Hour).Unix()}, e.AppleID.Key),
		e.AppleID.TokenWith(t, jwt.MapClaims{"iss": "https://appleid.apple.com", "aud": testutil.BundleID, "sub": "x",
			"exp": time.Now().Add(-time.Hour).Unix()}, e.AppleID.Key),
		testutil.NewAppleIDProvider(t).Token(t, "apple-sub-3", testutil.BundleID, ""),
	}
	for i, b := range bad {
		if r := e.Do("POST", "/v1/auth/apple", "", map[string]any{"identity_token": b}); r.Status != 401 {
			t.Fatalf("bad token %d accepted: %d %s", i, r.Status, r.Body)
		}
	}

	// Link Apple to an email account; the same Apple ID cannot be linked twice.
	bob := e.Register("bob@example.com", "Bob")
	tok2 := e.AppleID.Token(t, "apple-sub-bob", testutil.BundleID, "")
	me := e.Must(200, "POST", "/v1/me/link/apple", bob.Token, map[string]any{"identity_token": tok2}).Map(t)
	if me["has_apple"] != true {
		t.Fatalf("link apple: %v", me)
	}
	carol := e.Register("carol@example.com", "Carol")
	if r := e.Do("POST", "/v1/me/link/apple", carol.Token, map[string]any{"identity_token": tok2}); r.Status != 409 {
		t.Fatalf("link taken apple id: %d", r.Status)
	}
	// Link email+password to the Apple-only account.
	appleTok := r["access_token"].(string)
	if r := e.Do("POST", "/v1/me/link/email", appleTok, map[string]any{"email": "bob@example.com", "password": "password123"}); r.Status != 409 {
		t.Fatalf("link taken email: %d", r.Status)
	}
	e.Must(200, "POST", "/v1/me/link/email", appleTok, map[string]any{"email": "a1@privaterelay.appleid.com", "password": "password123"})
	e.Must(200, "POST", "/v1/auth/email/login", "", map[string]string{"email": "a1@privaterelay.appleid.com", "password": "password123"})
}

func TestAccountDeletion(t *testing.T) {
	e := testutil.NewEnv(t, nil)
	creator := e.Register("creator@example.com", "Creator")
	fan := e.Register("fan@example.com", "Fan")
	id := e.Publish(creator.Token, nil)
	e.Approve(id)
	e.Must(200, "POST", "/v1/wallpapers/"+id+"/like", fan.Token, nil)
	e.Must(201, "POST", "/v1/wallpapers/"+id+"/comments", fan.Token, map[string]string{"body": "nice"})

	e.Must(204, "DELETE", "/v1/me", fan.Token, nil)
	w := e.Must(200, "GET", "/v1/wallpapers/"+id, "", nil).Map(t)
	stats := w["stats"].(map[string]any)
	if stats["likes"] != float64(0) || stats["comments"] != float64(0) {
		t.Fatalf("counters not updated after account deletion: %v", stats)
	}
	if r := e.Do("GET", "/v1/me", fan.Token, nil); r.Status != 401 {
		t.Fatalf("deleted account still authenticates: %d", r.Status)
	}

	// Deleting the creator deletes their unsold wallpapers.
	e.Must(204, "DELETE", "/v1/me", creator.Token, nil)
	e.Must(404, "GET", "/v1/wallpapers/"+id, "", nil)
}

func TestDeletedSoldWallpaperStaysWithBuyer(t *testing.T) {
	e := testutil.NewEnv(t, nil)
	creator := e.Register("seller@example.com", "Seller")
	buyer := e.Register("buyer@example.com", "Buyer")
	stranger := e.Register("stranger@example.com", "Stranger")
	id := e.Publish(creator.Token, map[string]any{"title": "Sold", "access": "paid", "price_tier": "tier1"})
	e.Approve(id)
	e.Must(200, "POST", "/v1/purchases/mock", buyer.Token, map[string]any{"product_id": "tier1", "wallpaper_id": id})

	// The creator deletes their account: the sold item is kept for the buyer.
	e.Must(204, "DELETE", "/v1/me", creator.Token, nil)
	e.Must(404, "GET", "/v1/wallpapers/"+id, stranger.Token, nil)
	e.Must(404, "GET", "/v1/wallpapers/"+id, "", nil)
	w := e.Must(200, "GET", "/v1/wallpapers/"+id, buyer.Token, nil).Map(t)
	if w["viewer"].(map[string]any)["owned"] != true {
		t.Fatalf("buyer view: %v", w["viewer"])
	}
	dl := e.Must(200, "POST", "/v1/wallpapers/"+id+"/download", buyer.Token, map[string]string{"platform": "ios"}).Map(t)
	assets := dl["assets"].([]any)
	if len(assets) == 0 {
		t.Fatal("no assets for buyer")
	}
	for _, a := range assets {
		u := a.(map[string]any)["url"].(string)
		resp, err := http.Get(u)
		if err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
		if resp.StatusCode != 200 {
			t.Fatalf("asset %s after creator deletion: %d", a.(map[string]any)["role"], resp.StatusCode)
		}
	}
}
