// Erelia account gateway. Keycloak owns identities; game servers redeem one-time tickets.
package main

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net/http"
	"net/url"
	"os"
	"os/signal"
	"syscall"
	"regexp"
	"strings"
	"sync"
	"time"
)

const ticketTTL = 30 * time.Second
const maxTickets = 4096
var hex64 = regexp.MustCompile("^[0-9a-f]{64}$")
var opaque = regexp.MustCompile("^[A-Za-z0-9_-]{43}$")
var errUnauthorized = errors.New("invalid identity")
var errMissingClaims = errors.New("identity provider omitted required claims")
var errEmailUnverified = errors.New("email verification required")

type identity struct {
	AccountID string `json:"account_id"`
	Name string `json:"name"`
}

type verifier struct {
	issuer, clientID, secret, audience string
	http *http.Client
}

func (v verifier) verify(ctx context.Context, token string) (identity, error) {
	if token == "" || len(token) > 16384 {
		return identity{}, errUnauthorized
	}
	form := url.Values{"token": {token}, "token_type_hint": {"access_token"}}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, v.issuer+"/protocol/openid-connect/token/introspect", strings.NewReader(form.Encode()))
	if err != nil { return identity{}, err }
	req.SetBasicAuth(v.clientID, v.secret)
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	resp, err := v.http.Do(req)
	if err != nil { return identity{}, err }
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK { return identity{}, errors.New("identity provider unavailable") }
	var claims struct {
		Active bool `json:"active"`
		Issuer string `json:"iss"`
		Subject string `json:"sub"`
		Expires int64 `json:"exp"`
		Audience json.RawMessage `json:"aud"`
		Type string `json:"typ"`
		EmailVerified *bool `json:"email_verified"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, 65536)).Decode(&claims); err != nil {
		return identity{}, err
	}
	var aud []string
	var single string
	if json.Unmarshal(claims.Audience, &single) == nil { aud = []string{single} } else if json.Unmarshal(claims.Audience, &aud) != nil { return identity{}, errUnauthorized }
	allowed := false
	for _, a := range aud { if a == v.audience { allowed = true } }
	if !claims.Active || claims.Issuer != v.issuer || claims.Expires <= time.Now().Unix() || !allowed || claims.Type != "Bearer" {
		return identity{}, errUnauthorized
	}
	// A valid, audience-bound response without these mandatory claims usually
	// indicates missing Keycloak scope mappers. Never derive identity from email.
	if claims.Subject == "" || claims.EmailVerified == nil {
		return identity{}, errMissingClaims
	}
	if len(claims.Subject) > 256 {
		return identity{}, errUnauthorized
	}
	if !*claims.EmailVerified {
		return identity{}, errEmailUnverified
	}
	// Stable, issuer-scoped pseudonym; legacy account migration is separate.
	id := hash(v.issuer+"\x00"+claims.Subject)
	return identity{AccountID: id[:32], Name: "Player-"+id[:12]}, nil
}

func hash(s string) string {
	h := sha256.Sum256([]byte(s))
	return hex.EncodeToString(h[:])
}

type ticket struct {
	challenge, accessToken string
	expires time.Time
}

type gateway struct {
	verify func(context.Context, string) (identity, error)
	mu sync.Mutex
	tickets map[string]ticket
	slots chan struct{}
}

func (g *gateway) issue(challenge, accessToken string) (string, error) {
	var raw [32]byte
	if _, err := rand.Read(raw[:]); err != nil { return "", err }
	value := base64.RawURLEncoding.EncodeToString(raw[:])
	g.mu.Lock()
	defer g.mu.Unlock()
	now := time.Now()
	for key, t := range g.tickets { if !now.Before(t.expires) { delete(g.tickets, key) } }
	if len(g.tickets) >= maxTickets { return "", errors.New("ticket capacity reached") }
	g.tickets[hash(value)] = ticket{challenge, accessToken, now.Add(ticketTTL)}
	return value, nil
}

func (g *gateway) consume(value, proof string) (ticket, bool) {
	g.mu.Lock()
	defer g.mu.Unlock()
	key := hash(value)
	t, ok := g.tickets[key]
	if !ok || !time.Now().Before(t.expires) || t.challenge != hash(proof) { return ticket{}, false }
	delete(g.tickets, key)
	return t, true
}

func reply(w http.ResponseWriter, status int, body any) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(body)
}

func fail(w http.ResponseWriter, status int, code string) { reply(w,status,map[string]string{"error":code}) }

// Only fixed error categories are logged; never log tokens, claims or user identifiers.
func identityFailure(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, errUnauthorized):
		fail(w, 401, "invalid_session")
	case errors.Is(err, errEmailUnverified):
		fail(w, 401, "email_verification_required")
	case errors.Is(err, errMissingClaims):
		log.Print("OIDC introspection omitted required identity claims; check the basic and email scopes")
		fail(w, 503, "identity_configuration_error")
	default:
		log.Print("OIDC introspection request failed")
		fail(w, 503, "identity_unavailable")
	}
}

func (g *gateway) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if r.Method == http.MethodGet && r.URL.Path == "/healthz" {
		reply(w,200,map[string]string{"status":"ok"}); return
	}
	if r.Method != http.MethodPost { fail(w,405,"method_not_allowed"); return }
	select { case g.slots <- struct{}{}: defer func(){ <-g.slots }(); default: fail(w,503,"busy"); return }
	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()
	d := json.NewDecoder(http.MaxBytesReader(w,r.Body,8192))
	var fields map[string]string
	if d.Decode(&fields) != nil || d.Decode(new(any)) != io.EOF { fail(w,400,"invalid_body"); return }
	switch r.URL.Path {
	case "/identity":
		if len(fields) != 0 { fail(w,400,"invalid_arguments"); return }
		bearer, ok := strings.CutPrefix(r.Header.Get("Authorization"),"Bearer ")
		if !ok { fail(w,401,"invalid_session"); return }
		id, err := g.verify(ctx,bearer)
		if err != nil {
			identityFailure(w, err); return
		}
		reply(w,200,id)
	case "/direct-ticket":
		if len(fields)!=1 || !hex64.MatchString(fields["challenge"]) { fail(w,400,"invalid_challenge"); return }
		bearer, ok := strings.CutPrefix(r.Header.Get("Authorization"),"Bearer ")
		if !ok { fail(w,401,"invalid_session"); return }
		if _, err := g.verify(ctx,bearer); err != nil {
			identityFailure(w, err); return
		}
		value, err := g.issue(fields["challenge"],bearer)
		if err != nil { fail(w,503,"busy"); return }
		reply(w,200,map[string]string{"ticket":value})
	case "/direct-redeem":
		if len(fields)!=2 || !hex64.MatchString(fields["proof"]) || !opaque.MatchString(fields["ticket"]) { fail(w,400,"invalid_proof"); return }
		t, ok := g.consume(fields["ticket"],fields["proof"])
		if !ok { fail(w,403,"invalid_ticket"); return }
		id, err := g.verify(ctx,t.accessToken)
		if err != nil {
			if errors.Is(err,errUnauthorized) || errors.Is(err,errEmailUnverified) { fail(w,403,"invalid_ticket") } else { identityFailure(w, err) }; return
		}
		reply(w,200,id)
	default: fail(w,404,"unknown_route")
	}
}

func main() {
	config, err := readConfig()
	if err != nil { log.Fatal(err) }
	v := verifier{config.Issuer,config.ClientID,config.Secret,config.Audience,&http.Client{Timeout:4*time.Second, CheckRedirect:func(*http.Request,[]*http.Request) error { return http.ErrUseLastResponse }}}
	g := &gateway{verify:v.verify,tickets:make(map[string]ticket),slots:make(chan struct{},32)}
	s := &http.Server{Addr:config.Listen,Handler:g,ReadHeaderTimeout:3*time.Second,ReadTimeout:5*time.Second,WriteTimeout:8*time.Second,IdleTimeout:15*time.Second,MaxHeaderBytes:32768}
	ctx, stop := signal.NotifyContext(context.Background(),os.Interrupt,syscall.SIGTERM)
	defer stop()
	go func(){ <-ctx.Done(); shutdown,cancel := context.WithTimeout(context.Background(),5*time.Second); defer cancel(); _ = s.Shutdown(shutdown) }()
	log.Print("EreliaAccountServer listening on "+s.Addr)
	if err := s.ListenAndServe(); !errors.Is(err,http.ErrServerClosed) { log.Fatal(err) }
}
