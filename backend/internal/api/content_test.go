package api_test

import (
	"io"
	"net/http"
	"strings"
	"testing"

	"github.com/tempforAI/wallpaper/backend/internal/testutil"
)

type page struct {
	Items []struct {
		ID     string `json:"id"`
		Title  string `json:"title"`
		Status string `json:"status"`
		Access string `json:"access"`
		Viewer struct {
			Liked     bool `json:"liked"`
			Favorited bool `json:"favorited"`
			Owned     bool `json:"owned"`
			Entitled  bool `json:"entitled"`
		} `json:"viewer"`
		Stats struct {
			Likes     int `json:"likes"`
			Favorites int `json:"favorites"`
			Comments  int `json:"comments"`
			Downloads int `json:"downloads"`
		} `json:"stats"`
	} `json:"items"`
	NextCursor *string `json:"next_cursor"`
}

func ids(p page) []string {
	out := make([]string, len(p.Items))
	for i, it := range p.Items {
		out[i] = it.ID
	}
	return out
}

func has(list []string, id string) bool {
	for _, x := range list {
		if x == id {
			return true
		}
	}
	return false
}

func getPage(t *testing.T, e *testutil.Env, path, token string) page {
	t.Helper()
	var p page
	e.Must(200, "GET", path, token, nil).JSON(t, &p)
	return p
}

func TestPublishReviewAndFeed(t *testing.T) {
	e := testutil.NewEnv(t, nil)
	admin := e.Admin("admin@example.com")
	alice := e.Register("alice@example.com", "Alice")
	bob := e.Register("bob@example.com", "Bob")
	cat := e.Must(201, "POST", "/v1/admin/categories", admin.Token, map[string]any{"slug": "nature", "name": "自然", "sort": 1}).Map(t)

	// Upload validation.
	if r := e.Do("POST", "/v1/uploads", alice.Token, map[string]any{"filename": "a", "content_type": "application/pdf", "size_bytes": 10, "role": "original"}); r.Status != 400 {
		t.Fatalf("bad content type: %d", r.Status)
	}
	if r := e.Do("POST", "/v1/uploads", alice.Token, map[string]any{"filename": "a", "content_type": "image/png", "size_bytes": 51 << 20, "role": "original"}); r.Status != 400 {
		t.Fatalf("too large: %d", r.Status)
	}
	if r := e.Do("POST", "/v1/uploads", alice.Token, map[string]any{"filename": "a", "content_type": "image/png", "size_bytes": 10, "role": "video"}); r.Status != 400 {
		t.Fatalf("role/type mismatch: %d", r.Status)
	}

	// Presigned PUT enforces the signed content type.
	up := e.Must(200, "POST", "/v1/uploads", alice.Token, map[string]any{"filename": "a.png", "content_type": "image/png", "size_bytes": 5, "role": "original"}).Map(t)
	req, _ := http.NewRequest("PUT", up["upload_url"].(string), strings.NewReader("hello"))
	req.Header.Set("Content-Type", "image/jpeg")
	if resp, err := http.DefaultClient.Do(req); err != nil || resp.StatusCode != 403 {
		t.Fatalf("PUT with wrong content type should be rejected: %v %v", resp.StatusCode, err)
	}

	// Publishing validation: keys must belong to the uploader; required assets.
	bobKey := e.Upload(bob.Token, "original", "image/png", []byte("bob"))
	thumb := e.Upload(alice.Token, "thumbnail", "image/jpeg", []byte("t"))
	r := e.Do("POST", "/v1/wallpapers", alice.Token, map[string]any{
		"title": "Stolen", "kind": "static", "assets": []map[string]any{
			{"role": "original", "key": bobKey, "content_type": "image/png", "size_bytes": 3},
			{"role": "thumbnail", "key": thumb, "content_type": "image/jpeg", "size_bytes": 1},
		}})
	if r.Status != 400 {
		t.Fatalf("foreign key accepted: %d %s", r.Status, r.Body)
	}
	if r := e.Do("POST", "/v1/wallpapers", alice.Token, map[string]any{
		"title": "No original", "kind": "static", "assets": []map[string]any{
			{"role": "thumbnail", "key": thumb, "content_type": "image/jpeg", "size_bytes": 1}}}); r.Status != 400 {
		t.Fatalf("missing original accepted: %d", r.Status)
	}
	if r := e.Do("POST", "/v1/wallpapers", alice.Token, map[string]any{
		"title": "Live without video", "kind": "live", "assets": []map[string]any{
			{"role": "thumbnail", "key": thumb, "content_type": "image/jpeg", "size_bytes": 1}}}); r.Status != 400 {
		t.Fatalf("live without video accepted: %d", r.Status)
	}
	notUploaded := e.Must(200, "POST", "/v1/uploads", alice.Token, map[string]any{"filename": "a", "content_type": "image/png", "size_bytes": 10, "role": "original"}).Map(t)["key"].(string)
	if r := e.Do("POST", "/v1/wallpapers", alice.Token, map[string]any{
		"title": "Not uploaded", "kind": "static", "assets": []map[string]any{
			{"role": "original", "key": notUploaded, "content_type": "image/png", "size_bytes": 10},
			{"role": "thumbnail", "key": thumb, "content_type": "image/jpeg", "size_bytes": 1}}}); r.Status != 400 {
		t.Fatalf("missing object accepted: %d", r.Status)
	}

	// A valid live wallpaper.
	video := e.Upload(alice.Token, "video", "video/mp4", []byte("mp4"))
	live := e.Must(201, "POST", "/v1/wallpapers", alice.Token, map[string]any{
		"title": "Waves", "kind": "live", "category_id": cat["id"], "tags": []string{"#Ocean", "ocean", "Loop"},
		"assets": []map[string]any{
			{"role": "video", "key": video, "content_type": "video/mp4", "width": 1920, "height": 1080, "size_bytes": 3, "duration_ms": 5000},
			{"role": "thumbnail", "key": thumb, "content_type": "image/jpeg", "size_bytes": 1},
		}}).Map(t)
	if live["status"] != "pending" || live["duration_ms"] != float64(5000) || live["category"].(map[string]any)["slug"] != "nature" {
		t.Fatalf("created: %v", live)
	}
	if tags := live["tags"].([]any); len(tags) != 2 || tags[0] != "loop" || tags[1] != "ocean" {
		t.Fatalf("tags not normalized: %v", tags)
	}
	id := live["id"].(string)
	// The same asset key cannot be used twice.
	if r := e.Do("POST", "/v1/wallpapers", alice.Token, map[string]any{
		"title": "Dup", "kind": "live", "assets": []map[string]any{
			{"role": "video", "key": video, "content_type": "video/mp4", "size_bytes": 3},
			{"role": "thumbnail", "key": e.Upload(alice.Token, "thumbnail", "image/jpeg", []byte("t2")), "content_type": "image/jpeg", "size_bytes": 2},
		}}); r.Status != 409 {
		t.Fatalf("reused key: %d %s", r.Status, r.Body)
	}

	// Pending: visible to creator and admin only, not in feeds.
	e.Must(200, "GET", "/v1/wallpapers/"+id, alice.Token, nil)
	e.Must(200, "GET", "/v1/wallpapers/"+id, admin.Token, nil)
	e.Must(404, "GET", "/v1/wallpapers/"+id, bob.Token, nil)
	e.Must(404, "GET", "/v1/wallpapers/"+id, "", nil)
	if has(ids(getPage(t, e, "/v1/feed?tab=latest", "")), id) {
		t.Fatal("pending item in feed")
	}
	if p := getPage(t, e, "/v1/me/wallpapers?status=pending", alice.Token); !has(ids(p), id) {
		t.Fatal("pending item missing from my wallpapers")
	}
	if p := getPage(t, e, "/v1/admin/wallpapers?status=pending", admin.Token); !has(ids(p), id) {
		t.Fatal("pending item missing from review queue")
	}
	e.Must(403, "GET", "/v1/admin/wallpapers", alice.Token, nil)

	// Reject needs a reason; rejected items show the reason to the owner.
	e.Must(400, "POST", "/v1/admin/wallpapers/"+id+"/reject", admin.Token, map[string]string{})
	rej := e.Must(200, "POST", "/v1/admin/wallpapers/"+id+"/reject", admin.Token, map[string]string{"reason": "画质太低"}).Map(t)
	if rej["status"] != "rejected" || rej["reject_reason"] != "画质太低" {
		t.Fatalf("reject: %v", rej)
	}
	e.Must(200, "POST", "/v1/admin/wallpapers/"+id+"/approve", admin.Token, nil)

	// Approved: everywhere.
	for _, path := range []string{"/v1/feed?tab=latest", "/v1/feed", "/v1/feed?tab=popular", "/v1/feed?category=nature",
		"/v1/feed?tag=ocean", "/v1/feed?kind=live", "/v1/feed?access=free", "/v1/users/" + alice.ID + "/wallpapers"} {
		if !has(ids(getPage(t, e, path, "")), id) {
			t.Fatalf("approved item missing from %s", path)
		}
	}
	if has(ids(getPage(t, e, "/v1/feed?kind=static", "")), id) || has(ids(getPage(t, e, "/v1/feed?category=city", "")), id) {
		t.Fatal("filters not applied")
	}
	e.Must(400, "GET", "/v1/feed?tab=nope", "", nil)
	e.Must(401, "GET", "/v1/feed?tab=following", "", nil)

	// Following feed.
	if has(ids(getPage(t, e, "/v1/feed?tab=following", bob.Token)), id) {
		t.Fatal("following feed shows unfollowed creator")
	}
	f := e.Must(200, "POST", "/v1/users/"+alice.ID+"/follow", bob.Token, nil).Map(t)
	if f["following"] != true || f["followers"] != float64(1) {
		t.Fatalf("follow: %v", f)
	}
	if !has(ids(getPage(t, e, "/v1/feed?tab=following", bob.Token)), id) {
		t.Fatal("following feed missing followed creator")
	}

	// Owner edit; others cannot edit.
	e.Must(403, "PATCH", "/v1/wallpapers/"+id, bob.Token, map[string]any{"title": "x"})
	ed := e.Must(200, "PATCH", "/v1/wallpapers/"+id, alice.Token, map[string]any{"title": "Waves 2", "tags": []string{"sea"}, "category_id": nil}).Map(t)
	if ed["title"] != "Waves 2" || ed["category"] != nil || len(ed["tags"].([]any)) != 1 {
		t.Fatalf("edit: %v", ed)
	}

	// Remove hides it again; delete by owner.
	e.Must(200, "POST", "/v1/admin/wallpapers/"+id+"/remove", admin.Token, map[string]string{"reason": "侵权"})
	e.Must(404, "GET", "/v1/wallpapers/"+id, bob.Token, nil)
	e.Must(403, "DELETE", "/v1/wallpapers/"+id, bob.Token, nil)
	e.Must(204, "DELETE", "/v1/wallpapers/"+id, alice.Token, nil)
	e.Must(404, "GET", "/v1/wallpapers/"+id, admin.Token, nil)
}

func TestFeedPagination(t *testing.T) {
	e := testutil.NewEnv(t, nil)
	alice := e.Register("alice@example.com", "Alice")
	var all []string
	for i := 0; i < 5; i++ {
		id := e.Publish(alice.Token, map[string]any{"title": "W"})
		e.Approve(id)
		all = append(all, id)
	}
	for _, tab := range []string{"latest", "recommended", "popular"} {
		seen := map[string]bool{}
		path := "/v1/feed?limit=2&tab=" + tab
		pages := 0
		for path != "" {
			p := getPage(t, e, path, "")
			pages++
			for _, id := range ids(p) {
				if seen[id] {
					t.Fatalf("%s: duplicate %s", tab, id)
				}
				seen[id] = true
			}
			path = ""
			if p.NextCursor != nil {
				path = "/v1/feed?limit=2&tab=" + tab + "&cursor=" + *p.NextCursor
			}
		}
		if len(seen) != 5 || pages != 3 {
			t.Fatalf("%s: saw %d items in %d pages", tab, len(seen), pages)
		}
	}
	e.Must(400, "GET", "/v1/feed?cursor=!!!", "", nil)
}

func TestEntitlementsAndDownloads(t *testing.T) {
	e := testutil.NewEnv(t, nil)
	creator := e.Register("creator@example.com", "Creator")
	user := e.Register("user@example.com", "User")
	admin := e.Admin("admin@example.com")
	free := e.Publish(creator.Token, map[string]any{"title": "Free"})
	member := e.Publish(creator.Token, map[string]any{"title": "Member", "access": "membership"})
	paid := e.Publish(creator.Token, map[string]any{"title": "Paid", "access": "paid", "price_tier": "tier1"})
	if r := e.Do("POST", "/v1/wallpapers", creator.Token, map[string]any{"title": "x", "kind": "static", "access": "paid", "price_tier": "tier9"}); r.Status != 400 {
		t.Fatalf("unknown tier: %d", r.Status)
	}
	for _, id := range []string{free, member, paid} {
		e.Approve(id)
	}

	// Paid items expose the price; anonymous viewers are entitled to free only.
	w := e.Must(200, "GET", "/v1/wallpapers/"+paid, "", nil).Map(t)
	price := w["price"].(map[string]any)
	if price["tier"] != "tier1" || price["amount_cents"] != float64(600) || price["apple_product_id"] != "com.tempforai.wallpaper.tier1" {
		t.Fatalf("price: %v", price)
	}
	if w["viewer"].(map[string]any)["entitled"] != false {
		t.Fatal("anonymous entitled to paid")
	}
	if fw := e.Must(200, "GET", "/v1/wallpapers/"+free, "", nil).Map(t); fw["price"] != nil || fw["viewer"].(map[string]any)["entitled"] != true {
		t.Fatalf("free: %v", fw)
	}

	// Free download works anonymously and returns signed URLs that work.
	d := e.Must(200, "POST", "/v1/wallpapers/"+free+"/download", "", map[string]string{"platform": "android"}).Map(t)
	assets := d["assets"].([]any)
	if len(assets) != 2 || d["expires_at"] == nil {
		t.Fatalf("download: %v", d)
	}
	for _, a := range assets {
		m := a.(map[string]any)
		resp, err := http.Get(m["url"].(string))
		if err != nil || resp.StatusCode != 200 {
			t.Fatalf("asset url: %v %v", resp.StatusCode, err)
		}
		b, _ := io.ReadAll(resp.Body)
		resp.Body.Close()
		if m["role"] == "original" && string(b) != "fake-png-original" {
			t.Fatalf("asset content: %q", b)
		}
		// Tampered signature is rejected.
		resp2, _ := http.Get(strings.Replace(m["url"].(string), "sig=", "sig=00", 1))
		if resp2.StatusCode != 403 {
			t.Fatalf("tampered URL: %d", resp2.StatusCode)
		}
		resp2.Body.Close()
	}
	e.Must(400, "POST", "/v1/wallpapers/"+free+"/download", "", map[string]string{"platform": "windows"})

	// Membership item: 401 anonymous, 402 non-member, 200 creator/admin/member.
	e.Must(401, "POST", "/v1/wallpapers/"+member+"/download", "", map[string]string{"platform": "ios"})
	if r := e.Do("POST", "/v1/wallpapers/"+member+"/download", user.Token, map[string]string{"platform": "ios"}); r.Status != 402 || r.ErrorCode() != "payment_required" {
		t.Fatalf("non-member: %d %s", r.Status, r.Body)
	}
	e.Must(200, "POST", "/v1/wallpapers/"+member+"/download", creator.Token, map[string]string{"platform": "ios"})
	e.Must(200, "POST", "/v1/wallpapers/"+member+"/download", admin.Token, map[string]string{"platform": "ios"})
	pr := e.Must(200, "POST", "/v1/purchases/mock", user.Token, map[string]any{"product_id": "monthly"}).Map(t)
	if pr["me"].(map[string]any)["membership"].(map[string]any)["active"] != true {
		t.Fatalf("membership not active: %v", pr)
	}
	e.Must(200, "POST", "/v1/wallpapers/"+member+"/download", user.Token, map[string]string{"platform": "ios"})
	if n := testutil.Scalar[int](e, `SELECT count(*) FROM downloads WHERE member_download AND user_id = $1`, user.ID); n != 1 {
		t.Fatalf("member downloads recorded: %d", n)
	}
	// Members are not entitled to paid items.
	e.Must(402, "POST", "/v1/wallpapers/"+paid+"/download", user.Token, map[string]string{"platform": "ios"})

	// Buying the paid item entitles the buyer.
	e.Must(400, "POST", "/v1/purchases/mock", user.Token, map[string]any{"product_id": "tier2", "wallpaper_id": paid})
	e.Must(400, "POST", "/v1/purchases/mock", user.Token, map[string]any{"product_id": "tier1"})
	e.Must(200, "POST", "/v1/purchases/mock", user.Token, map[string]any{"product_id": "tier1", "wallpaper_id": paid})
	v := e.Must(200, "GET", "/v1/wallpapers/"+paid, user.Token, nil).Map(t)["viewer"].(map[string]any)
	if v["owned"] != true || v["entitled"] != true {
		t.Fatalf("after purchase: %v", v)
	}
	e.Must(200, "POST", "/v1/wallpapers/"+paid+"/download", user.Token, map[string]string{"platform": "macos"})

	// Download history and counters (one count per user per day).
	e.Must(200, "POST", "/v1/wallpapers/"+free+"/download", user.Token, map[string]string{"platform": "macos"})
	e.Must(200, "POST", "/v1/wallpapers/"+free+"/download", user.Token, map[string]string{"platform": "macos"})
	if p := getPage(t, e, "/v1/me/downloads", user.Token); len(p.Items) != 3 {
		t.Fatalf("my downloads: %v", ids(p))
	}
	if n := e.Must(200, "GET", "/v1/wallpapers/"+free, "", nil).Map(t)["stats"].(map[string]any)["downloads"]; n != float64(2) {
		t.Fatalf("download counter: %v", n)
	}
	if p := getPage(t, e, "/v1/me/purchases", user.Token); len(p.Items) != 2 {
		t.Fatalf("purchases: %d", len(p.Items))
	}
}

func TestSocialCountersAndComments(t *testing.T) {
	e := testutil.NewEnv(t, nil)
	alice := e.Register("alice@example.com", "Alice")
	bob := e.Register("bob@example.com", "Bob")
	carol := e.Register("carol@example.com", "Carol")
	admin := e.Admin("admin@example.com")
	id := e.Publish(alice.Token, nil)

	// Cannot react to a pending item.
	e.Must(404, "POST", "/v1/wallpapers/"+id+"/like", bob.Token, nil)
	e.Approve(id)

	if r := e.Must(200, "POST", "/v1/wallpapers/"+id+"/like", bob.Token, nil).Map(t); r["liked"] != true || r["likes"] != float64(1) {
		t.Fatalf("like: %v", r)
	}
	// Idempotent.
	if r := e.Must(200, "POST", "/v1/wallpapers/"+id+"/like", bob.Token, nil).Map(t); r["likes"] != float64(1) {
		t.Fatalf("double like: %v", r)
	}
	e.Must(200, "POST", "/v1/wallpapers/"+id+"/like", carol.Token, nil)
	if r := e.Must(200, "DELETE", "/v1/wallpapers/"+id+"/like", carol.Token, nil).Map(t); r["liked"] != false || r["likes"] != float64(1) {
		t.Fatalf("unlike: %v", r)
	}
	if r := e.Must(200, "DELETE", "/v1/wallpapers/"+id+"/like", carol.Token, nil).Map(t); r["likes"] != float64(1) {
		t.Fatalf("double unlike: %v", r)
	}
	if r := e.Must(200, "POST", "/v1/wallpapers/"+id+"/favorite", bob.Token, nil).Map(t); r["favorited"] != true || r["favorites"] != float64(1) {
		t.Fatalf("favorite: %v", r)
	}
	w := e.Must(200, "GET", "/v1/wallpapers/"+id, bob.Token, nil).Map(t)
	if v := w["viewer"].(map[string]any); v["liked"] != true || v["favorited"] != true {
		t.Fatalf("viewer flags: %v", v)
	}
	if !has(ids(getPage(t, e, "/v1/me/likes", bob.Token)), id) || !has(ids(getPage(t, e, "/v1/me/favorites", bob.Token)), id) {
		t.Fatal("my likes/favorites")
	}

	// Comments and replies.
	e.Must(400, "POST", "/v1/wallpapers/"+id+"/comments", bob.Token, map[string]string{"body": "  "})
	e.Must(400, "POST", "/v1/wallpapers/"+id+"/comments", bob.Token, map[string]string{"body": strings.Repeat("长", 501)})
	c1 := e.Must(201, "POST", "/v1/wallpapers/"+id+"/comments", bob.Token, map[string]string{"body": "好看!"}).Map(t)
	reply := e.Must(201, "POST", "/v1/wallpapers/"+id+"/comments", carol.Token, map[string]any{"body": "同意", "parent_id": c1["id"]}).Map(t)
	nested := e.Must(201, "POST", "/v1/wallpapers/"+id+"/comments", alice.Token, map[string]any{"body": "谢谢", "parent_id": reply["id"]}).Map(t)
	if nested["parent_id"] != c1["id"] {
		t.Fatalf("reply to reply should attach to the top comment: %v", nested)
	}
	var comments struct {
		Items []struct {
			ID        string `json:"id"`
			CanDelete bool   `json:"can_delete"`
			User      struct {
				DisplayName string `json:"display_name"`
			} `json:"user"`
		} `json:"items"`
	}
	e.Must(200, "GET", "/v1/wallpapers/"+id+"/comments", bob.Token, nil).JSON(t, &comments)
	if len(comments.Items) != 3 || comments.Items[0].ID != nested["id"] || comments.Items[2].ID != c1["id"] || !comments.Items[2].CanDelete || comments.Items[0].CanDelete {
		t.Fatalf("comments: %+v", comments)
	}
	if n := e.Must(200, "GET", "/v1/wallpapers/"+id, "", nil).Map(t)["stats"].(map[string]any)["comments"]; n != float64(3) {
		t.Fatalf("comment counter: %v", n)
	}
	e.Must(403, "DELETE", "/v1/comments/"+c1["id"].(string), carol.Token, nil)
	e.Must(204, "DELETE", "/v1/comments/"+reply["id"].(string), admin.Token, nil)
	e.Must(204, "DELETE", "/v1/comments/"+c1["id"].(string), bob.Token, nil) // cascades to the nested reply
	if n := e.Must(200, "GET", "/v1/wallpapers/"+id, "", nil).Map(t)["stats"].(map[string]any)["comments"]; n != float64(0) {
		t.Fatalf("comment counter after deletes: %v", n)
	}

	// Follows and profiles.
	e.Must(400, "POST", "/v1/users/"+alice.ID+"/follow", alice.Token, nil)
	e.Must(200, "POST", "/v1/users/"+alice.ID+"/follow", bob.Token, nil)
	e.Must(200, "POST", "/v1/users/"+alice.ID+"/follow", carol.Token, nil)
	if r := e.Must(200, "DELETE", "/v1/users/"+alice.ID+"/follow", carol.Token, nil).Map(t); r["following"] != false || r["followers"] != float64(1) {
		t.Fatalf("unfollow: %v", r)
	}
	prof := e.Must(200, "GET", "/v1/users/"+alice.ID, bob.Token, nil).Map(t)
	stats := prof["stats"].(map[string]any)
	if stats["followers"] != float64(1) || stats["wallpapers"] != float64(1) || stats["likes_received"] != float64(1) ||
		prof["viewer"].(map[string]any)["following"] != true || prof["viewer"].(map[string]any)["is_self"] != false {
		t.Fatalf("profile: %v", prof)
	}
	var fl struct {
		Items []struct {
			ID string `json:"id"`
		} `json:"items"`
	}
	e.Must(200, "GET", "/v1/users/"+alice.ID+"/followers", "", nil).JSON(t, &fl)
	if len(fl.Items) != 1 || fl.Items[0].ID != bob.ID {
		t.Fatalf("followers: %+v", fl)
	}
	e.Must(200, "GET", "/v1/users/"+bob.ID+"/following", "", nil).JSON(t, &fl)
	if len(fl.Items) != 1 || fl.Items[0].ID != alice.ID {
		t.Fatalf("following: %+v", fl)
	}

	// Reports.
	e.Must(400, "POST", "/v1/reports", bob.Token, map[string]string{"target_type": "planet", "target_id": id, "reason": "x"})
	rep := e.Must(201, "POST", "/v1/reports", bob.Token, map[string]string{"target_type": "wallpaper", "target_id": id, "reason": "抄袭"}).Map(t)
	again := e.Must(201, "POST", "/v1/reports", bob.Token, map[string]string{"target_type": "wallpaper", "target_id": id, "reason": "抄袭"}).Map(t)
	if rep["id"] != again["id"] {
		t.Fatal("duplicate open report created")
	}
	var reports struct {
		Items []map[string]any `json:"items"`
	}
	e.Must(200, "GET", "/v1/admin/reports?status=open", admin.Token, nil).JSON(t, &reports)
	if len(reports.Items) != 1 {
		t.Fatalf("reports: %v", reports)
	}
	e.Must(204, "POST", "/v1/admin/reports/"+rep["id"].(string)+"/resolve", admin.Token, nil)
	e.Must(200, "GET", "/v1/admin/reports", admin.Token, nil).JSON(t, &reports)
	if len(reports.Items) != 0 {
		t.Fatal("resolved report still open")
	}

	// Ban hides the user and their content.
	e.Must(403, "POST", "/v1/admin/users/"+admin.ID+"/ban", admin.Token, nil)
	e.Must(204, "POST", "/v1/admin/users/"+alice.ID+"/ban", admin.Token, map[string]string{"reason": "spam"})
	e.Must(403, "GET", "/v1/me", alice.Token, nil)
	e.Must(404, "GET", "/v1/users/"+alice.ID, "", nil)
	if has(ids(getPage(t, e, "/v1/feed?tab=latest", "")), id) {
		t.Fatal("banned creator's wallpaper still in feed")
	}
	e.Must(204, "POST", "/v1/admin/users/"+alice.ID+"/unban", admin.Token, nil)
	e.Must(200, "GET", "/v1/me", alice.Token, nil)
}

func TestSearchAndDiscovery(t *testing.T) {
	e := testutil.NewEnv(t, nil)
	alice := e.Register("alice@example.com", "星河漫游")
	bob := e.Register("bob@example.com", "Bob")
	a := e.Publish(alice.Token, map[string]any{"title": "北极光 Aurora", "description": "冰岛的夜空", "tags": []string{"night", "4k"}})
	b := e.Publish(bob.Token, map[string]any{"title": "City 100%", "tags": []string{"city", "night"}})
	c := e.Publish(bob.Token, map[string]any{"title": "Pending aurora"})
	e.Approve(a)
	e.Approve(b)

	cases := map[string][]string{
		"aurora":   {a},
		"北极":       {a},
		"冰岛":       {a},
		"night":    {a, b},
		"#night":   {a, b},
		"星河":       {a},
		"100%":     {b},
		"night 4k": {a},
		"nothing":  {},
	}
	for q, want := range cases {
		got := ids(getPage(t, e, "/v1/search?q="+urlQuery(q), ""))
		if len(got) != len(want) {
			t.Fatalf("search %q: got %v want %v", q, got, want)
		}
		for _, w := range want {
			if !has(got, w) {
				t.Fatalf("search %q: missing %s", q, w)
			}
		}
		if has(got, c) {
			t.Fatalf("search %q returned a pending item", q)
		}
	}
	e.Must(400, "GET", "/v1/search?q=", "", nil)
	if got := ids(getPage(t, e, "/v1/search?q=night&kind=live", "")); len(got) != 0 {
		t.Fatalf("kind filter: %v", got)
	}

	var users struct {
		Items []struct {
			ID string `json:"id"`
		} `json:"items"`
	}
	e.Must(200, "GET", "/v1/search/users?q=星河", "", nil).JSON(t, &users)
	if len(users.Items) != 1 || users.Items[0].ID != alice.ID {
		t.Fatalf("user search: %+v", users)
	}

	var tags struct {
		Items []struct {
			Name  string `json:"name"`
			Count int    `json:"count"`
		} `json:"items"`
	}
	e.Must(200, "GET", "/v1/tags/popular?limit=5", "", nil).JSON(t, &tags)
	if len(tags.Items) == 0 || tags.Items[0].Name != "night" || tags.Items[0].Count != 2 {
		t.Fatalf("popular tags: %+v", tags)
	}
	rel := ids(getPage(t, e, "/v1/wallpapers/"+a+"/related", ""))
	if len(rel) != 1 || rel[0] != b {
		t.Fatalf("related: %v", rel)
	}
	var cats struct {
		Items []any `json:"items"`
	}
	e.Must(200, "GET", "/v1/categories", "", nil).JSON(t, &cats)
	if cats.Items == nil {
		t.Fatal("categories must be a list")
	}
	e.Must(200, "GET", "/healthz", "", nil)
	if r := e.Do("GET", "/v1/nope", "", nil); r.Status != 404 || r.ErrorCode() != "not_found" {
		t.Fatalf("unknown endpoint: %d %s", r.Status, r.Body)
	}
}

func urlQuery(s string) string {
	r := strings.NewReplacer("%", "%25", "#", "%23", " ", "+", "&", "%26")
	return r.Replace(s)
}
