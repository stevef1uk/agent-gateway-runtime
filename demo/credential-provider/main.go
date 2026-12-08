// Command credential-provider is an intentionally local-only OpenBao demo.
package main

import (
	"crypto/subtle"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"time"
)

const demoKey = "credential-demo-key"

type provider struct {
	client    *http.Client
	baoURL    string
	token     string
	provider  string
	reference string
	agent     string
	resource  string
	baoPath   string
}

func (p *provider) serveHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	if r.Method == http.MethodGet && r.URL.Path == "/v1/health" {
		req, err := http.NewRequestWithContext(r.Context(), http.MethodGet, p.baoURL+"/v1/sys/health", nil)
		if err != nil {
			http.Error(w, "unavailable", http.StatusServiceUnavailable)
			return
		}
		resp, err := p.client.Do(req)
		if err != nil {
			http.Error(w, "unavailable", http.StatusServiceUnavailable)
			return
		}
		defer resp.Body.Close()
		if resp.StatusCode != http.StatusOK {
			http.Error(w, "unavailable", http.StatusServiceUnavailable)
			return
		}
		w.WriteHeader(http.StatusNoContent)
		return
	}
	if r.Method != http.MethodPost || r.URL.Path != "/v1/credential" {
		http.NotFound(w, r)
		return
	}
	var input struct {
		ProviderID          string `json:"provider_id"`
		CredentialReference string `json:"credential_reference"`
		AgentID             string `json:"agent_id"`
		Resource            string `json:"resource"`
		Action              string `json:"action"`
	}
	decoder := json.NewDecoder(http.MaxBytesReader(w, r.Body, 16<<10))
	if err := decoder.Decode(&input); err != nil {
		http.Error(w, "bad request", http.StatusBadRequest)
		return
	}
	var trailing any
	if err := decoder.Decode(&trailing); !errors.Is(err, io.EOF) {
		http.Error(w, "bad request", http.StatusBadRequest)
		return
	}
	if input.ProviderID != p.provider || input.CredentialReference != p.reference || input.AgentID != p.agent ||
		input.Resource != p.resource || input.Action != "read" {
		http.NotFound(w, r)
		return
	}
	req, err := http.NewRequestWithContext(r.Context(), http.MethodGet, p.baoURL+p.baoPath, nil)
	if err != nil {
		http.Error(w, "unavailable", http.StatusServiceUnavailable)
		return
	}
	req.Header.Set("X-Vault-Token", p.token)
	resp, err := p.client.Do(req)
	if err != nil {
		http.Error(w, "unavailable", http.StatusServiceUnavailable)
		return
	}
	defer resp.Body.Close()
	if resp.StatusCode == http.StatusNotFound {
		http.NotFound(w, r)
		return
	}
	if resp.StatusCode != http.StatusOK {
		http.Error(w, "unavailable", http.StatusServiceUnavailable)
		return
	}
	var data struct {
		Data struct {
			Data struct {
				Value string `json:"value"`
			} `json:"data"`
		} `json:"data"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, 64<<10)).Decode(&data); err != nil || data.Data.Data.Value == "" {
		http.Error(w, "unavailable", http.StatusServiceUnavailable)
		return
	}
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(struct {
		Type  string `json:"type"`
		Value []byte `json:"value"`
	}{"api_key", []byte(data.Data.Data.Value)})
}

func upstream(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	if r.URL.Path == "/healthz" {
		w.WriteHeader(http.StatusNoContent)
		return
	}
	if subtle.ConstantTimeCompare([]byte(r.Header.Get("X-API-Key")), []byte(demoKey)) != 1 {
		http.Error(w, "unauthorized", http.StatusUnauthorized)
		return
	}
	w.Header().Set("Content-Type", "application/json")
	_, _ = w.Write([]byte(`{"authenticated":true}`))
}

func main() {
	if len(os.Args) > 1 && os.Args[1] == "upstream" {
		server := &http.Server{Addr: ":8095", Handler: http.HandlerFunc(upstream), ReadHeaderTimeout: 5 * time.Second}
		log.Fatal(server.ListenAndServe())
	}
	socket := "/run/credential-provider/provider.sock"
	if info, err := os.Lstat(socket); err == nil {
		if info.Mode()&os.ModeSocket == 0 {
			log.Fatal("provider socket path is not a socket")
		}
		if err := os.Remove(socket); err != nil {
			log.Fatal("remove stale provider socket:", err)
		}
	} else if !os.IsNotExist(err) {
		log.Fatal("inspect provider socket:", err)
	}
	listener, err := net.Listen("unix", socket)
	if err != nil {
		log.Fatal("listen:", err)
	}
	if err := os.Chmod(socket, 0660); err != nil {
		log.Fatal("restrict socket permissions:", err)
	}
	token := os.Getenv("BAO_TOKEN")
	if token == "" {
		log.Fatal("BAO_TOKEN is required")
	}
	p := &provider{
		baoURL:   "http://openbao:8200",
		token:    token,
		provider: "demo-openbao", reference: "demo-search", agent: "credential-demo-agent",
		resource: "/credential-demo", baoPath: "/v1/secret/data/gateway/search",
		client: &http.Client{Timeout: 2 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error {
			return http.ErrUseLastResponse
		}},
	}
	switch os.Getenv("CREDENTIAL_DEMO_MODE") {
	case "":
	case "api-ninjas":
		p.baoURL = "http://bao-ninjas:8200"
		p.provider = "openbao"
		p.reference = "api-ninjas-key"
		p.agent = "api-ninjas-demo-agent"
		p.resource = "/api-catalog-demo"
		p.baoPath = "/v1/secret/data/gateway/api-ninjas"
	default:
		log.Fatal("unknown CREDENTIAL_DEMO_MODE")
	}
	server := &http.Server{
		Handler: http.HandlerFunc(p.serveHTTP), ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout: 5 * time.Second, WriteTimeout: 5 * time.Second,
	}
	log.Fatal(server.Serve(listener))
}
