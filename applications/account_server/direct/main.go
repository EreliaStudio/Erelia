// Erelia direct account server: standalone username/password authority for the
// in-game client and direct game-server tickets, with no external runtime.
package main

import (
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"time"
)

const (
	sessionTTL      = 8 * time.Hour
	ticketTTL       = 30 * time.Second
	maxBody         = 8192
	iterations      = 120000
	keyLength       = 32
	defaultListen   = "127.0.0.1:8080"
	maxPendingTicks = 4096
)

var (
	usernamePattern = regexp.MustCompile(`^[a-z0-9][a-z0-9_-]{2,31}$`)
	emailPattern    = regexp.MustCompile(`^[^\s@]+@[^\s@]+\.[^\s@]+$`)
	hex64Pattern    = regexp.MustCompile(`^[0-9a-f]{64}$`)
	opaquePattern   = regexp.MustCompile(`^[A-Za-z0-9_-]{43}$`)
)

type account struct {
	ID       string `json:"id"`
	Username string `json:"username"`
	Name     string `json:"name"`
	Salt     string `json:"salt"`
	Password string `json:"password"`
}

type session struct {
	AccountID string `json:"account_id"`
	Expires   int64  `json:"expires"`
}

type ticket struct {
	AccountID string
	Challenge string
	Expires   time.Time
}

type persisted struct {
	Accounts map[string]*account `json:"accounts"`
	Sessions map[string]session  `json:"sessions"`
}

type store struct {
	mu         sync.Mutex
	path       string
	accounts   map[string]*account
	byUsername map[string]string
	sessions   map[string]session
	tickets    map[string]ticket
}

type apiError struct {
	status int
	code   string
}

func (e *apiError) Error() string { return e.code }

func fail(code string) error {
	status := http.StatusBadRequest
	switch code {
	case "invalid_credentials":
		status = http.StatusUnauthorized
	case "invalid_session":
		status = http.StatusUnauthorized
	case "registration_unavailable":
		status = http.StatusConflict
	case "invalid_ticket":
		status = http.StatusForbidden
	case "unknown_route":
		status = http.StatusNotFound
	case "method_not_allowed":
		status = http.StatusMethodNotAllowed
	case "rate_limited":
		status = http.StatusTooManyRequests
	case "busy", "storage_unavailable", "account_service_unavailable":
		status = http.StatusServiceUnavailable
	}
	return &apiError{status: status, code: code}
}

func defaultDataPath() string {
	if dir, err := os.UserConfigDir(); err == nil && dir != "" {
		return filepath.Join(dir, "Erelia", "accounts.json")
	}
	return "accounts.json"
}

func newStore(path string) (*store, error) {
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return nil, err
	}
	s := &store{
		path:       path,
		accounts:   map[string]*account{},
		byUsername: map[string]string{},
		sessions:   map[string]session{},
		tickets:    map[string]ticket{},
	}
	raw, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) {
		return s, nil
	}
	if err != nil {
		return nil, err
	}
	if len(raw) == 0 {
		return s, nil
	}
	var data persisted
	if err := json.Unmarshal(raw, &data); err != nil {
		return nil, fmt.Errorf("read account store: %w", err)
	}
	if data.Accounts != nil {
		s.accounts = data.Accounts
	}
	if data.Sessions != nil {
		s.sessions = data.Sessions
	}
	for id, entry := range s.accounts {
		if entry == nil || entry.ID != id || !usernamePattern.MatchString(entry.Username) || entry.Username != strings.ToLower(entry.Username) {
			return nil, errors.New("account store contains an invalid entry")
		}
		if _, duplicate := s.byUsername[entry.Username]; duplicate {
			return nil, errors.New("account store contains duplicate usernames")
		}
		s.byUsername[entry.Username] = id
	}
	return s, nil
}

func (s *store) saveLocked() error {
	data := persisted{Accounts: s.accounts, Sessions: s.sessions}
	raw, err := json.MarshalIndent(data, "", "  ")
	if err != nil {
		return err
	}
	raw = append(raw, '\n')
	temp, err := os.CreateTemp(filepath.Dir(s.path), ".accounts-*.tmp")
	if err != nil {
		return err
	}
	name := temp.Name()
	defer os.Remove(name)
	if err := temp.Chmod(0o600); err != nil {
		temp.Close()
		return err
	}
	if _, err := temp.Write(raw); err != nil {
		temp.Close()
		return err
	}
	if err := temp.Sync(); err != nil {
		temp.Close()
		return err
	}
	if err := temp.Close(); err != nil {
		return err
	}
	return os.Rename(name, s.path)
}

func randomBytes(size int) ([]byte, error) {
	value := make([]byte, size)
	if _, err := rand.Read(value); err != nil {
		return nil, err
	}
	return value, nil
}

func newAccountID() (string, error) {
	value, err := randomBytes(16)
	if err != nil {
		return "", err
	}
	return hex.EncodeToString(value), nil
}

func newToken() (string, error) {
	value, err := randomBytes(32)
	if err != nil {
		return "", err
	}
	return base64.RawURLEncoding.EncodeToString(value), nil
}

func digest(value string) string {
	sum := sha256.Sum256([]byte(value))
	return hex.EncodeToString(sum[:])
}

func pbkdf2SHA256(password, salt []byte, count, size int) []byte {
	prf := hmac.New(sha256.New, password)
	hashSize := prf.Size()
	blocks := (size + hashSize - 1) / hashSize
	result := make([]byte, 0, blocks*hashSize)
	var counter [4]byte
	for block := 1; block <= blocks; block++ {
		prf.Reset()
		prf.Write(salt)
		binary.BigEndian.PutUint32(counter[:], uint32(block))
		prf.Write(counter[:])
		u := prf.Sum(nil)
		t := append([]byte(nil), u...)
		for i := 1; i < count; i++ {
			prf.Reset()
			prf.Write(u)
			u = prf.Sum(nil)
			for j := range t {
				t[j] ^= u[j]
			}
		}
		result = append(result, t...)
	}
	return result[:size]
}

func validIdentifier(fields map[string]string) (string, bool) {
	if value, ok := fields["username"]; ok {
		value = strings.ToLower(strings.TrimSpace(value))
		return value, usernamePattern.MatchString(value)
	}
	if value, ok := fields["email"]; ok {
		value = strings.ToLower(strings.TrimSpace(value))
		return value, len(value) <= 254 && emailPattern.MatchString(value)
	}
	return "", false
}

func onlyFields(fields map[string]string, names ...string) bool {
	if len(fields) != len(names) {
		return false
	}
	for _, name := range names {
		if _, ok := fields[name]; !ok {
			return false
		}
	}
	return true
}

func decodeFields(r *http.Request) (map[string]string, error) {
	decoder := json.NewDecoder(io.LimitReader(r.Body, maxBody+1))
	var fields map[string]string
	if err := decoder.Decode(&fields); err != nil || fields == nil {
		return nil, fail("invalid_body")
	}
	var extra any
	if err := decoder.Decode(&extra); err != io.EOF {
		return nil, fail("invalid_body")
	}
	return fields, nil
}

func bearer(r *http.Request) string {
	value := r.Header.Get("Authorization")
	if !strings.HasPrefix(value, "Bearer ") {
		return ""
	}
	value = strings.TrimPrefix(value, "Bearer ")
	if len(value) > 256 || value == "" {
		return ""
	}
	return value
}

func (s *store) createSessionLocked(accountID string) (string, error) {
	token, err := newToken()
	if err != nil {
		return "", err
	}
	now := time.Now()
	for key, value := range s.sessions {
		if value.Expires <= now.Unix() {
			delete(s.sessions, key)
		}
	}
	s.sessions[digest(token)] = session{AccountID: accountID, Expires: now.Add(sessionTTL).Unix()}
	if err := s.saveLocked(); err != nil {
		delete(s.sessions, digest(token))
		return "", err
	}
	return token, nil
}

func (s *store) accountForSessionLocked(token string) (*account, error) {
	if token == "" {
		return nil, fail("invalid_session")
	}
	key := digest(token)
	entry, ok := s.sessions[key]
	if !ok || entry.Expires <= time.Now().Unix() {
		delete(s.sessions, key)
		return nil, fail("invalid_session")
	}
	accountEntry := s.accounts[entry.AccountID]
	if accountEntry == nil {
		return nil, fail("invalid_session")
	}
	return accountEntry, nil
}

func (s *store) authenticate(fields map[string]string, register bool) (map[string]string, error) {
	identifier, valid := validIdentifier(fields)
	password, hasPassword := fields["password"]
	if !valid || !hasPassword || len(password) < 15 || len(password) > 128 {
		return nil, fail("invalid_credentials_format")
	}
	if len(fields) != 2 {
		return nil, fail("invalid_body")
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if register {
		if _, exists := s.byUsername[identifier]; exists {
			return nil, fail("registration_unavailable")
		}
		id, err := newAccountID()
		if err != nil {
			return nil, fail("storage_unavailable")
		}
		salt, err := randomBytes(16)
		if err != nil {
			return nil, fail("storage_unavailable")
		}
		hash := pbkdf2SHA256([]byte(password), salt, iterations, keyLength)
		entry := &account{
			ID:       id,
			Username: identifier,
			Name:     "Player-" + id[:12],
			Salt:     hex.EncodeToString(salt),
			Password: hex.EncodeToString(hash),
		}
		s.accounts[id] = entry
		s.byUsername[identifier] = id
		token, err := s.createSessionLocked(id)
		if err != nil {
			delete(s.accounts, id)
			delete(s.byUsername, identifier)
			return nil, fail("storage_unavailable")
		}
		return map[string]string{"session": token, "name": entry.Name, "account_id": entry.ID, "username": entry.Username}, nil
	}
	id, exists := s.byUsername[identifier]
	if !exists {
		return nil, fail("invalid_credentials")
	}
	entry := s.accounts[id]
	salt, err := hex.DecodeString(entry.Salt)
	if err != nil {
		return nil, fail("storage_unavailable")
	}
	candidate := pbkdf2SHA256([]byte(password), salt, iterations, keyLength)
	expected, err := hex.DecodeString(entry.Password)
	if err != nil {
		return nil, fail("storage_unavailable")
	}
	if subtle.ConstantTimeCompare(candidate, expected) != 1 {
		return nil, fail("invalid_credentials")
	}
	token, err := s.createSessionLocked(id)
	if err != nil {
		return nil, fail("storage_unavailable")
	}
	return map[string]string{"session": token, "name": entry.Name, "account_id": entry.ID, "username": entry.Username}, nil
}

func (s *store) identity(token string) (map[string]string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	entry, err := s.accountForSessionLocked(token)
	if err != nil {
		return nil, err
	}
	return map[string]string{"account_id": entry.ID, "name": entry.Name, "username": entry.Username}, nil
}

func (s *store) logout(token string) (map[string]string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if token != "" {
		delete(s.sessions, digest(token))
		_ = s.saveLocked()
	}
	return map[string]string{}, nil
}

func (s *store) directTicket(fields map[string]string, token string) (map[string]string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	entry, err := s.accountForSessionLocked(token)
	if err != nil {
		return nil, err
	}
	challenge, hasChallenge := fields["challenge"]
	if !onlyFields(fields, "challenge") || !hasChallenge || !hex64Pattern.MatchString(challenge) {
		return nil, fail("invalid_challenge")
	}
	now := time.Now()
	for key, pending := range s.tickets {
		if !now.Before(pending.Expires) {
			delete(s.tickets, key)
		}
	}
	if len(s.tickets) >= maxPendingTicks {
		return nil, fail("busy")
	}
	value, err := newToken()
	if err != nil {
		return nil, fail("busy")
	}
	s.tickets[digest(value)] = ticket{AccountID: entry.ID, Challenge: challenge, Expires: now.Add(ticketTTL)}
	return map[string]string{"ticket": value}, nil
}

func (s *store) directRedeem(fields map[string]string) (map[string]string, error) {
	proof, hasProof := fields["proof"]
	value, hasTicket := fields["ticket"]
	if !onlyFields(fields, "proof", "ticket") || !hasProof || !hasTicket || !hex64Pattern.MatchString(proof) || !opaquePattern.MatchString(value) {
		return nil, fail("invalid_proof")
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	key := digest(value)
	pending, ok := s.tickets[key]
	if !ok || !time.Now().Before(pending.Expires) || subtle.ConstantTimeCompare([]byte(pending.Challenge), []byte(digest(proof))) != 1 {
		return nil, fail("invalid_ticket")
	}
	delete(s.tickets, key)
	entry := s.accounts[pending.AccountID]
	if entry == nil {
		return nil, fail("invalid_ticket")
	}
	return map[string]string{"account_id": entry.ID, "name": entry.Name}, nil
}

func (s *store) serveHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	if r.Method == http.MethodGet && r.URL.Path == "/healthz" {
		writeJSON(w, http.StatusOK, map[string]string{"status": "ok"})
		return
	}
	if r.Method != http.MethodPost {
		writeError(w, fail("method_not_allowed"))
		return
	}
	path := r.URL.Path
	fields, err := decodeFields(r)
	if err != nil {
		writeError(w, err)
		return
	}
	var result map[string]string
	switch path {
	case "/register":
		result, err = s.authenticate(fields, true)
	case "/login":
		result, err = s.authenticate(fields, false)
	case "/identity":
		if len(fields) != 0 {
			err = fail("invalid_arguments")
			break
		}
		result, err = s.identity(bearer(r))
	case "/logout":
		if len(fields) != 0 {
			err = fail("invalid_arguments")
			break
		}
		result, err = s.logout(bearer(r))
	case "/direct-ticket":
		result, err = s.directTicket(fields, bearer(r))
	case "/direct-redeem":
		result, err = s.directRedeem(fields)
	default:
		err = fail("unknown_route")
	}
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func writeJSON(w http.ResponseWriter, status int, value any) {
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(value)
}

func writeError(w http.ResponseWriter, err error) {
	var api *apiError
	if errors.As(err, &api) {
		writeJSON(w, api.status, map[string]string{"error": api.code})
		return
	}
	writeJSON(w, http.StatusServiceUnavailable, map[string]string{"error": "storage_unavailable"})
}

func main() {
	listen := flag.String("listen", defaultListen, "HTTP listen address")
	data := flag.String("data", defaultDataPath(), "Account store JSON path")
	flag.Parse()
	backend, err := newStore(*data)
	if err != nil {
		log.Fatal(err)
	}
	server := &http.Server{
		Addr:              *listen,
		Handler:           http.HandlerFunc(backend.serveHTTP),
		ReadHeaderTimeout: 3 * time.Second,
		ReadTimeout:       5 * time.Second,
		WriteTimeout:      8 * time.Second,
		IdleTimeout:       15 * time.Second,
		MaxHeaderBytes:    32768,
	}
	listener, err := net.Listen("tcp", *listen)
	if err != nil {
		log.Fatal(err)
	}
	fmt.Printf("ACCOUNT_DIRECT_READY %s\n", listener.Addr().String())
	if err := server.Serve(listener); !errors.Is(err, http.ErrServerClosed) {
		log.Fatal(err)
	}
}
