package main

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
)

type harness struct {
	t     *testing.T
	store *store
	http  *httptest.Server
}

func newHarness(t *testing.T) *harness {
	t.Helper()
	backend, err := newStore(filepath.Join(t.TempDir(), "accounts.json"))
	if err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(http.HandlerFunc(backend.serveHTTP))
	t.Cleanup(server.Close)
	return &harness{t: t, store: backend, http: server}
}

func (h *harness) post(path, bearer string, body any) (int, map[string]string) {
	h.t.Helper()
	var reader *strings.Reader
	switch value := body.(type) {
	case string:
		reader = strings.NewReader(value)
	default:
		raw, err := json.Marshal(body)
		if err != nil {
			h.t.Fatal(err)
		}
		reader = strings.NewReader(string(raw))
	}
	request, err := http.NewRequest(http.MethodPost, h.http.URL+path, reader)
	if err != nil {
		h.t.Fatal(err)
	}
	request.Header.Set("Content-Type", "application/json")
	if bearer != "" {
		if !strings.HasPrefix(bearer, "Bearer ") {
			bearer = "Bearer " + bearer
		}
		request.Header.Set("Authorization", bearer)
	}
	response, err := http.DefaultClient.Do(request)
	if err != nil {
		h.t.Fatal(err)
	}
	defer response.Body.Close()
	result := map[string]string{}
	if err := json.NewDecoder(response.Body).Decode(&result); err != nil {
		h.t.Fatal(err)
	}
	return response.StatusCode, result
}

func (h *harness) register(username, password string) map[string]string {
	h.t.Helper()
	status, result := h.post("/register", "", map[string]string{"username": username, "password": password})
	if status != http.StatusOK {
		h.t.Fatalf("register status %d: %v", status, result)
	}
	return result
}

func (h *harness) ticket(session string) string {
	h.t.Helper()
	proof := strings.Repeat("a", 64)
	sum := sha256.Sum256([]byte(proof))
	status, result := h.post("/direct-ticket", "Bearer "+session, map[string]string{"challenge": hex.EncodeToString(sum[:])})
	if status != http.StatusOK {
		h.t.Fatalf("ticket status %d: %v", status, result)
	}
	if len(result["ticket"]) != 43 {
		h.t.Fatalf("invalid ticket: %q", result["ticket"])
	}
	return result["ticket"]
}

func TestRegisterLoginIdentityAndLogout(t *testing.T) {
	h := newHarness(t)
	registered := h.register("Builder_One", "A valid password 2026")
	if registered["username"] != "builder_one" || len(registered["account_id"]) != 32 || registered["session"] == "" {
		t.Fatalf("unexpected registration: %v", registered)
	}
	status, duplicate := h.post("/register", "", map[string]string{"username": "builder_one", "password": "A valid password 2026"})
	if status != http.StatusConflict || duplicate["error"] != "registration_unavailable" {
		t.Fatalf("duplicate registration status %d: %v", status, duplicate)
	}
	status, wrong := h.post("/login", "", map[string]string{"username": "builder_one", "password": "Wrong password 2026"})
	if status != http.StatusUnauthorized || wrong["error"] != "invalid_credentials" {
		t.Fatalf("wrong password status %d: %v", status, wrong)
	}
	status, login := h.post("/login", "", map[string]string{"username": "builder_one", "password": "A valid password 2026"})
	if status != http.StatusOK || login["account_id"] != registered["account_id"] {
		t.Fatalf("login status %d: %v", status, login)
	}
	status, identity := h.post("/identity", "Bearer "+login["session"], map[string]string{})
	if status != http.StatusOK || identity["username"] != "builder_one" || identity["account_id"] != registered["account_id"] {
		t.Fatalf("identity status %d: %v", status, identity)
	}
	status, _ = h.post("/logout", "Bearer "+login["session"], map[string]string{})
	if status != http.StatusOK {
		t.Fatalf("logout status %d", status)
	}
	status, _ = h.post("/identity", "Bearer "+login["session"], map[string]string{})
	if status != http.StatusUnauthorized {
		t.Fatalf("logged-out session still valid: %d", status)
	}
	if _, err := newStore(h.store.path); err != nil {
		t.Fatalf("store did not reload: %v", err)
	}
}

func TestDirectTicketRedeemAndSingleUse(t *testing.T) {
	h := newHarness(t)
	registered := h.register("builder_one", "A valid password 2026")
	ticketValue := h.ticket(registered["session"])
	proof := strings.Repeat("a", 64)
	status, redeemed := h.post("/direct-redeem", "", map[string]string{"ticket": ticketValue, "proof": proof})
	if status != http.StatusOK || redeemed["account_id"] != registered["account_id"] || redeemed["name"] != registered["name"] {
		t.Fatalf("redeem status %d: %v", status, redeemed)
	}
	status, _ = h.post("/direct-redeem", "", map[string]string{"ticket": ticketValue, "proof": proof})
	if status != http.StatusForbidden {
		t.Fatalf("replay was accepted: %d", status)
	}
	ticketValue = h.ticket(registered["session"])
	status, _ = h.post("/direct-redeem", "", map[string]string{"ticket": ticketValue, "proof": strings.Repeat("b", 64)})
	if status != http.StatusForbidden {
		t.Fatalf("wrong proof was accepted: %d", status)
	}
}

func TestValidationAndExpiry(t *testing.T) {
	h := newHarness(t)
	status, _ := h.post("/register", "", map[string]string{"username": "ab", "password": "A valid password 2026"})
	if status != http.StatusBadRequest {
		t.Fatalf("short username accepted: %d", status)
	}
	status, _ = h.post("/register", "", map[string]string{"username": "builder_one", "password": "short"})
	if status != http.StatusBadRequest {
		t.Fatalf("short password accepted: %d", status)
	}
	status, _ = h.post("/register", "", "{")
	if status != http.StatusBadRequest {
		t.Fatalf("invalid JSON accepted: %d", status)
	}
	registered := h.register("builder_one", "A valid password 2026")
	h.store.mu.Lock()
	for key, entry := range h.store.sessions {
		entry.Expires = 0
		h.store.sessions[key] = entry
	}
	h.store.mu.Unlock()
	status, _ = h.post("/identity", "Bearer "+registered["session"], map[string]string{})
	if status != http.StatusUnauthorized {
		t.Fatalf("expired session accepted: %d", status)
	}
	status, _ = h.post("/direct-ticket", "Bearer "+registered["session"], map[string]string{"challenge": "bad"})
	if status != http.StatusUnauthorized {
		t.Fatalf("expired session issued ticket: %d", status)
	}
}

func TestHTTPHealthAndMethod(t *testing.T) {
	h := newHarness(t)
	response, err := http.Get(h.http.URL + "/healthz")
	if err != nil {
		t.Fatal(err)
	}
	response.Body.Close()
	if response.StatusCode != http.StatusOK {
		t.Fatalf("health status: %d", response.StatusCode)
	}
	response, err = http.Get(h.http.URL + "/login")
	if err != nil {
		t.Fatal(err)
	}
	response.Body.Close()
	if response.StatusCode != http.StatusMethodNotAllowed {
		t.Fatalf("GET login status: %d", response.StatusCode)
	}
}
