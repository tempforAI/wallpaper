// Package sms sends verification codes through a pluggable provider.
package sms

import (
	"context"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha1" //nolint:gosec // required by the Aliyun POP v1 signature
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/url"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/tempforAI/wallpaper/backend/internal/config"
)

// Provider delivers a verification code to a phone number (E.164).
type Provider interface {
	SendCode(ctx context.Context, phone, code string) error
}

// New builds the provider selected by the configuration.
func New(cfg *config.Config, log *slog.Logger) (Provider, error) {
	switch cfg.SMSProvider {
	case "console":
		return &Console{Log: log}, nil
	case "twilio":
		t := cfg.Twilio
		if t.AccountSID == "" || t.AuthToken == "" || (t.From == "" && t.MessagingServiceSID == "") {
			return nil, fmt.Errorf("twilio: TWILIO_ACCOUNT_SID, TWILIO_AUTH_TOKEN and TWILIO_FROM or TWILIO_MESSAGING_SERVICE_SID are required")
		}
		return &Twilio{Config: t, Client: &http.Client{Timeout: 15 * time.Second}}, nil
	case "aliyun":
		a := cfg.Aliyun
		if a.AccessKeyID == "" || a.AccessKeySecret == "" || a.SignName == "" || a.TemplateCode == "" {
			return nil, fmt.Errorf("aliyun: ALIYUN_ACCESS_KEY_ID, ALIYUN_ACCESS_KEY_SECRET, ALIYUN_SMS_SIGN_NAME and ALIYUN_SMS_TEMPLATE_CODE are required")
		}
		return &Aliyun{Config: a, Client: &http.Client{Timeout: 15 * time.Second}}, nil
	}
	return nil, fmt.Errorf("unknown SMS provider %q", cfg.SMSProvider)
}

// Console logs codes instead of sending them. Development only.
type Console struct{ Log *slog.Logger }

// SendCode implements Provider.
func (c *Console) SendCode(_ context.Context, phone, code string) error {
	c.Log.Warn("SMS (console provider, not sent)", "phone", phone, "code", code)
	return nil
}

// Recorder captures codes in memory. Used by tests.
type Recorder struct {
	mu    sync.Mutex
	codes map[string]string
}

// SendCode implements Provider.
func (r *Recorder) SendCode(_ context.Context, phone, code string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.codes == nil {
		r.codes = map[string]string{}
	}
	r.codes[phone] = code
	return nil
}

// Last returns the last code sent to phone.
func (r *Recorder) Last(phone string) string {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.codes[phone]
}

// Twilio sends through the Twilio Messages REST API.
type Twilio struct {
	Config  config.TwilioConfig
	Client  *http.Client
	BaseURL string // override for tests; default https://api.twilio.com
}

// SendCode implements Provider.
func (t *Twilio) SendCode(ctx context.Context, phone, code string) error {
	base := t.BaseURL
	if base == "" {
		base = "https://api.twilio.com"
	}
	form := url.Values{"To": {phone}, "Body": {fmt.Sprintf("Your verification code is %s. It expires in 5 minutes.", code)}}
	if t.Config.MessagingServiceSID != "" {
		form.Set("MessagingServiceSid", t.Config.MessagingServiceSID)
	} else {
		form.Set("From", t.Config.From)
	}
	endpoint := fmt.Sprintf("%s/2010-04-01/Accounts/%s/Messages.json", base, url.PathEscape(t.Config.AccountSID))
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, strings.NewReader(form.Encode()))
	if err != nil {
		return err
	}
	req.SetBasicAuth(t.Config.AccountSID, t.Config.AuthToken)
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	resp, err := t.Client.Do(req)
	if err != nil {
		return fmt.Errorf("twilio: %w", err)
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(io.LimitReader(resp.Body, 64<<10))
	if resp.StatusCode/100 != 2 {
		return fmt.Errorf("twilio: status %d: %s", resp.StatusCode, body)
	}
	return nil
}

// Aliyun sends through Dysms SendSms (POP API v1, HMAC-SHA1 signature).
// The template must contain a ${code} variable.
type Aliyun struct {
	Config config.AliyunSMSConfig
	Client *http.Client
	Now    func() time.Time
}

// SendCode implements Provider.
func (a *Aliyun) SendCode(ctx context.Context, phone, code string) error {
	now := time.Now
	if a.Now != nil {
		now = a.Now
	}
	nonce := make([]byte, 16)
	_, _ = rand.Read(nonce)
	tp, _ := json.Marshal(map[string]string{"code": code})
	params := map[string]string{
		"AccessKeyId":      a.Config.AccessKeyID,
		"Action":           "SendSms",
		"Format":           "JSON",
		"PhoneNumbers":     AliyunPhone(phone),
		"RegionId":         "cn-hangzhou",
		"SignName":         a.Config.SignName,
		"SignatureMethod":  "HMAC-SHA1",
		"SignatureNonce":   hex.EncodeToString(nonce),
		"SignatureVersion": "1.0",
		"TemplateCode":     a.Config.TemplateCode,
		"TemplateParam":    string(tp),
		"Timestamp":        now().UTC().Format("2006-01-02T15:04:05Z"),
		"Version":          "2017-05-25",
	}
	query := SignAliyunPOP(http.MethodGet, params, a.Config.AccessKeySecret)
	endpoint := a.Config.Endpoint
	if endpoint == "" {
		endpoint = "https://dysmsapi.aliyuncs.com/"
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint+"?"+query, nil)
	if err != nil {
		return err
	}
	resp, err := a.Client.Do(req)
	if err != nil {
		return fmt.Errorf("aliyun sms: %w", err)
	}
	defer resp.Body.Close()
	var out struct {
		Code      string `json:"Code"`
		Message   string `json:"Message"`
		RequestID string `json:"RequestId"`
	}
	body, _ := io.ReadAll(io.LimitReader(resp.Body, 64<<10))
	if err := json.Unmarshal(body, &out); err != nil {
		return fmt.Errorf("aliyun sms: status %d: %s", resp.StatusCode, body)
	}
	if out.Code != "OK" {
		return fmt.Errorf("aliyun sms: %s: %s (request %s)", out.Code, out.Message, out.RequestID)
	}
	return nil
}

// AliyunPhone converts E.164 to the Dysms format: mainland numbers without
// the country code, international numbers as country code + number.
func AliyunPhone(phone string) string {
	if strings.HasPrefix(phone, "+86") {
		return phone[3:]
	}
	return strings.TrimPrefix(phone, "+")
}

// SignAliyunPOP returns the canonical query string including the Signature
// parameter, per the Aliyun POP v1 RPC signature algorithm.
func SignAliyunPOP(method string, params map[string]string, secret string) string {
	keys := make([]string, 0, len(params))
	for k := range params {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	parts := make([]string, len(keys))
	for i, k := range keys {
		parts[i] = popEncode(k) + "=" + popEncode(params[k])
	}
	canonical := strings.Join(parts, "&")
	stringToSign := method + "&" + popEncode("/") + "&" + popEncode(canonical)
	mac := hmac.New(sha1.New, []byte(secret+"&"))
	mac.Write([]byte(stringToSign))
	sig := base64.StdEncoding.EncodeToString(mac.Sum(nil))
	return "Signature=" + popEncode(sig) + "&" + canonical
}

func popEncode(s string) string {
	e := url.QueryEscape(s)
	e = strings.ReplaceAll(e, "+", "%20")
	e = strings.ReplaceAll(e, "*", "%2A")
	return strings.ReplaceAll(e, "%7E", "~")
}
