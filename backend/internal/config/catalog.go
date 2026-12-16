package config

import (
	"fmt"
	"strconv"
	"strings"
	"time"
)

// Default product catalog. Format of each entry:
//
//	MEMBERSHIP_PRODUCTS: id:period:amount_cents:apple_product_id:google_product_id
//	PRICE_TIERS:         id:amount_cents:apple_product_id:google_product_id
//
// Entries are separated by commas.
const (
	DefaultMembershipProducts = "monthly:P1M:1200:com.tempforai.wallpaper.member.monthly:member_monthly," +
		"yearly:P1Y:9800:com.tempforai.wallpaper.member.yearly:member_yearly"
	DefaultPriceTiers = "tier1:600:com.tempforai.wallpaper.tier1:wallpaper_tier1," +
		"tier2:1200:com.tempforai.wallpaper.tier2:wallpaper_tier2," +
		"tier3:3000:com.tempforai.wallpaper.tier3:wallpaper_tier3"
)

// Catalog is the set of products sold in the stores.
type Catalog struct {
	Currency    string
	Memberships []MembershipProduct
	Tiers       []PriceTier
}

// MembershipProduct is an auto-renewing subscription.
type MembershipProduct struct {
	ID              string `json:"id"`
	Period          string `json:"period"` // ISO 8601 duration: P1M, P1Y, P7D...
	AppleProductID  string `json:"apple_product_id"`
	GoogleProductID string `json:"google_product_id"`
	AmountCents     int64  `json:"amount_cents"`
	Currency        string `json:"currency"`
}

// PriceTier is a consumable product that unlocks one paid wallpaper.
type PriceTier struct {
	ID              string `json:"id"`
	AppleProductID  string `json:"apple_product_id"`
	GoogleProductID string `json:"google_product_id"`
	AmountCents     int64  `json:"amount_cents"`
	Currency        string `json:"currency"`
}

// Product is the result of a catalog lookup.
type Product struct {
	Membership *MembershipProduct
	Tier       *PriceTier
}

// ParseCatalog parses the catalog env vars.
func ParseCatalog(currency, memberships, tiers string) (Catalog, error) {
	c := Catalog{Currency: strings.ToUpper(currency)}
	for _, e := range list(memberships) {
		p := strings.Split(e, ":")
		if len(p) != 5 {
			return c, fmt.Errorf("MEMBERSHIP_PRODUCTS: bad entry %q", e)
		}
		amt, err := strconv.ParseInt(p[2], 10, 64)
		if err != nil || amt <= 0 {
			return c, fmt.Errorf("MEMBERSHIP_PRODUCTS: bad amount in %q", e)
		}
		if _, err := AddPeriod(time.Now(), p[1]); err != nil {
			return c, fmt.Errorf("MEMBERSHIP_PRODUCTS: %w", err)
		}
		c.Memberships = append(c.Memberships, MembershipProduct{
			ID: p[0], Period: p[1], AmountCents: amt, AppleProductID: p[3], GoogleProductID: p[4], Currency: c.Currency,
		})
	}
	for _, e := range list(tiers) {
		p := strings.Split(e, ":")
		if len(p) != 4 {
			return c, fmt.Errorf("PRICE_TIERS: bad entry %q", e)
		}
		amt, err := strconv.ParseInt(p[1], 10, 64)
		if err != nil || amt <= 0 {
			return c, fmt.Errorf("PRICE_TIERS: bad amount in %q", e)
		}
		c.Tiers = append(c.Tiers, PriceTier{
			ID: p[0], AmountCents: amt, AppleProductID: p[2], GoogleProductID: p[3], Currency: c.Currency,
		})
	}
	return c, nil
}

// Tier returns the tier with the given id.
func (c Catalog) Tier(id string) (*PriceTier, bool) {
	for i := range c.Tiers {
		if c.Tiers[i].ID == id {
			return &c.Tiers[i], true
		}
	}
	return nil, false
}

// Lookup finds a product by catalog id, Apple product id or Google product id.
func (c Catalog) Lookup(productID string) (Product, bool) {
	for i := range c.Memberships {
		m := &c.Memberships[i]
		if productID == m.ID || productID == m.AppleProductID || productID == m.GoogleProductID {
			return Product{Membership: m}, true
		}
	}
	for i := range c.Tiers {
		t := &c.Tiers[i]
		if productID == t.ID || productID == t.AppleProductID || productID == t.GoogleProductID {
			return Product{Tier: t}, true
		}
	}
	return Product{}, false
}

// AddPeriod adds a simple ISO 8601 period (PnY, PnM, PnW, PnD) to t.
func AddPeriod(t time.Time, period string) (time.Time, error) {
	if len(period) < 3 || period[0] != 'P' {
		return t, fmt.Errorf("unsupported period %q", period)
	}
	n, err := strconv.Atoi(period[1 : len(period)-1])
	if err != nil || n <= 0 {
		return t, fmt.Errorf("unsupported period %q", period)
	}
	switch period[len(period)-1] {
	case 'Y':
		return t.AddDate(n, 0, 0), nil
	case 'M':
		return t.AddDate(0, n, 0), nil
	case 'W':
		return t.AddDate(0, 0, 7*n), nil
	case 'D':
		return t.AddDate(0, 0, n), nil
	}
	return t, fmt.Errorf("unsupported period %q", period)
}
