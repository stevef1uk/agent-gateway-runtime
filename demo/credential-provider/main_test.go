package main

import (
	"encoding/base64"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

func TestProviderFetchesOnlyAllowedReference(t *testing.T) {
	var calls atomic.Int32
	bao := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		calls.Add(1)
		if r.URL.Path != "/v1/secret/data/gateway/search" || r.Header.Get("X-Vault-Token") != "token" {
			t.Errorf("unexpected OpenBao request")
		}
		_, _ = w.Write([]byte(`{"data":{"data":{"value":"secret-from-bao"}}}`))
	}))
	defer bao.Close()
	p := &provider{client: bao.Client(), baoURL: bao.URL, token: "token", provider: "demo-openbao",
		reference: "demo-search", agent: "credential-demo-agent", resource: "/credential-demo",
		baoPath: "/v1/secret/data/gateway/search"}
	valid := `{"provider_id":"demo-openbao","credential_reference":"demo-search","agent_id":"credential-demo-agent","resource":"/credential-demo","action":"read"}`
	for _, tc := range []struct {
		body string
		code int
	}{
		{valid, http.StatusOK},
		{strings.Replace(valid, "demo-openbao", "other", 1), http.StatusNotFound},
		{strings.Replace(valid, "demo-search", "other", 1), http.StatusNotFound},
		{strings.Replace(valid, "credential-demo-agent", "other", 1), http.StatusNotFound},
		{strings.Replace(valid, "/credential-demo", "/other", 1), http.StatusNotFound},
		{strings.Replace(valid, "read", "write", 1), http.StatusNotFound},
		{valid + `{}`, http.StatusBadRequest},
	} {
		w := httptest.NewRecorder()
		p.serveHTTP(w, httptest.NewRequest(http.MethodPost, "/v1/credential", strings.NewReader(tc.body)))
		if w.Code != tc.code {
			t.Fatalf("status %d, want %d", w.Code, tc.code)
		}
		if w.Code == http.StatusOK {
			var body struct{ Value string }
			if err := json.Unmarshal(w.Body.Bytes(), &body); err != nil {
				t.Fatal(err)
			}
			if body.Value != base64.StdEncoding.EncodeToString([]byte("secret-from-bao")) {
				t.Fatal("provider did not return the OpenBao value")
			}
		}
	}
	if calls.Load() != 1 {
		t.Fatalf("unexpected OpenBao calls: %d", calls.Load())
	}
}

func TestProviderFailsClosedAndUpstreamRequiresKey(t *testing.T) {
	bao := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		http.Error(w, "secret-sensitive-error", http.StatusServiceUnavailable)
	}))
	defer bao.Close()
	p := &provider{client: &http.Client{Timeout: time.Second}, baoURL: bao.URL, token: "token",
		provider: "demo-openbao", reference: "demo-search", agent: "credential-demo-agent",
		resource: "/credential-demo", baoPath: "/v1/secret/data/gateway/search"}
	w := httptest.NewRecorder()
	p.serveHTTP(w, httptest.NewRequest(http.MethodPost, "/v1/credential", strings.NewReader(
		`{"provider_id":"demo-openbao","credential_reference":"demo-search","agent_id":"credential-demo-agent","resource":"/credential-demo","action":"read"}`)))
	if w.Code != http.StatusServiceUnavailable || strings.Contains(w.Body.String(), "secret-sensitive-error") {
		t.Fatalf("unexpected provider failure: %d %q", w.Code, w.Body.String())
	}
	for _, key := range []string{"", demoKey} {
		req := httptest.NewRequest(http.MethodGet, "/credential-demo", nil)
		req.Header.Set("X-API-Key", key)
		w = httptest.NewRecorder()
		upstream(w, req)
		if key == "" && w.Code != http.StatusUnauthorized || key != "" && w.Code != http.StatusOK {
			t.Fatalf("unexpected upstream response: %d", w.Code)
		}
	}
}
