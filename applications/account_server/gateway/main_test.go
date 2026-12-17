package main

import (
	"context"
	"encoding/json"
 "errors"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

func gatewayFixture() *gateway {
	return &gateway{verify: func(_ context.Context, token string) (identity,error) {
		if token != "valid" { return identity{},errUnauthorized }
		return identity{"account","Player-test"},nil
	},tickets:map[string]ticket{},slots:make(chan struct{},32)}
}

func request(g *gateway, path, body, bearer string) (int,map[string]string) {
	r := httptest.NewRequest(http.MethodPost,path,strings.NewReader(body))
	if bearer != "" { r.Header.Set("Authorization","Bearer "+bearer) }
	w := httptest.NewRecorder()
	g.ServeHTTP(w,r)
	data := map[string]string{}
	_ = json.Unmarshal(w.Body.Bytes(),&data)
	return w.Code,data
}

func TestDirectTicketContract(t *testing.T) {
	g := gatewayFixture()
	proof := strings.Repeat("a",64)
	challenge := hash(proof)
	body := `{"challenge":"`+challenge+`"}`
	for _, tc := range []struct{path,body,bearer string; status int}{
		{"/identity",`{}`,"valid",200},
		{"/identity",`{}`,"",401},
		{"/direct-ticket",body,"bad",401},
		{"/direct-ticket",`{"challenge":"bad"}`,"valid",400},
		{"/direct-ticket",body+`{}`,"valid",400},
		{"/servers",`{}`,"valid",404},
	} {
		if code,_ := request(g,tc.path,tc.body,tc.bearer); code != tc.status { t.Fatalf("%s: got %d want %d",tc.path,code,tc.status) }
	}
	status, result := request(g,"/direct-ticket",body,"valid")
	if status != 200 || !opaque.MatchString(result["ticket"]) { t.Fatal("issuance failed") }
	value := result["ticket"]
	redeem := func(p string) (int,map[string]string) { return request(g,"/direct-redeem",`{"ticket":"`+value+`","proof":"`+p+`"}`,"") }
	if code,_ := redeem(strings.Repeat("b",64)); code != 403 { t.Fatal("wrong proof accepted") }
	var wins atomic.Int32
	var wg sync.WaitGroup
	for i:=0;i<8;i++ { wg.Add(1); go func(){ defer wg.Done(); if code,id := redeem(proof); code==200 && id["account_id"]=="account" { wins.Add(1) } }() }
	wg.Wait()
	if wins.Load()!=1 { t.Fatalf("redemption winners: %d",wins.Load()) }
	if code,_ := redeem(proof); code!=403 { t.Fatal("replay accepted") }
	_, result = request(g,"/direct-ticket",body,"valid")
	value = result["ticket"]
	g.mu.Lock()
	entry:=g.tickets[hash(value)]; entry.expires=time.Now().Add(-time.Second); g.tickets[hash(value)]=entry
	g.mu.Unlock()
	if code,_:=redeem(proof);code!=403 { t.Fatal("expired ticket accepted") }
	_, result = request(g,"/direct-ticket",body,"valid")
	value=result["ticket"]
	g.verify=func(context.Context,string)(identity,error){return identity{},errUnauthorized}
	if code,_:=redeem(proof);code!=403 { t.Fatal("revoked identity accepted") }
}

func TestVerifierClaims(t *testing.T) {
	var issuer string
	claims := map[string]any{"active":true,"sub":"stable-subject","aud":[]string{"gateway"},"typ":"Bearer","email_verified":true,"exp":time.Now().Unix()+60}
	s := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter,r *http.Request){
		if r.URL.Path!="/protocol/openid-connect/token/introspect" { t.Error("wrong endpoint") }
		user,pass,ok:=r.BasicAuth()
		if !ok || user!="gateway" || pass!="secret" { t.Error("wrong credentials") }
		claims["iss"]=issuer
		_ = json.NewEncoder(w).Encode(claims)
	}))
	defer s.Close()
	issuer=s.URL
	v:=verifier{issuer,"gateway","secret","gateway",s.Client()}
	id,err:=v.verify(context.Background(),"token")
	if err!=nil || len(id.AccountID)!=32 { t.Fatal("valid token rejected",err) }
	for _, tc := range []struct{key string; value any}{
		{"active",false},{"sub",""},{"aud",[]string{"other"}},{"typ","Refresh"},{"email_verified",false},{"exp",time.Now().Unix()-1},
	} {
		old:=claims[tc.key]; claims[tc.key]=tc.value
		if _,err:=v.verify(context.Background(),"token");err==nil { t.Fatalf("invalid %s accepted",tc.key) }
		claims[tc.key]=old
	}
}

func TestConfiguration(t *testing.T) {
	t.Setenv("TEST_GATEWAY_SECRET","test")
	path:=filepath.Join(t.TempDir(),"config.json")
	body:=`{"listen":"127.0.0.1:8080","issuer":"https://identity.example.test/realms/erelia","client_id":"gateway","audience":"gateway","secret_environment":"TEST_GATEWAY_SECRET"}`
	if err:=os.WriteFile(path,[]byte(body),0600);err!=nil {t.Fatal(err)}
	c,err:=loadConfig(path)
	if err!=nil || c.Secret!="test" {t.Fatal("valid config rejected",err)}
	for _, bad := range []string{
		strings.Replace(body,"https://","http://",1),
		strings.Replace(body,"127.0.0.1:8080","0.0.0.0:8080",1),
		strings.Replace(body,"TEST_GATEWAY_SECRET","MISSING_GATEWAY_SECRET",1),
		body+`{}`,
	} {
		if err:=os.WriteFile(path,[]byte(bad),0600);err!=nil {t.Fatal(err)}
		if _,err:=loadConfig(path);err==nil {t.Fatal("invalid configuration accepted")}
	}
}

func TestIdentityFailureCategories(t *testing.T) {
    for _, tc := range []struct{err error; status int; code string}{
        {errUnauthorized,401,"invalid_session"},
        {errEmailUnverified,401,"email_verification_required"},
        {errMissingClaims,503,"identity_configuration_error"},
        {errors.New("upstream failure"),503,"identity_unavailable"},
    } {
        g := gatewayFixture()
        g.verify = func(context.Context,string)(identity,error){ return identity{},tc.err }
        for _, endpoint := range []string{"/identity","/direct-ticket"} {
            payload := "{}"
            if endpoint == "/direct-ticket" { payload = `{"challenge":"`+strings.Repeat("a",64)+`"}` }
            got, response := request(g, endpoint, payload, "token")
            if got != tc.status || response["error"] != tc.code {
                t.Fatalf("%s: got %d %v, want %d %s",endpoint,got,response,tc.status,tc.code)
            }
        }
    }
}

func TestVerifierMissingClaims(t *testing.T) {
    var issuer string
    claims := map[string]any{"active":true,"sub":"stable-subject","aud":"gateway","typ":"Bearer","email_verified":true,"exp":time.Now().Unix()+60}
    s := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter,r *http.Request){
        claims["iss"]=issuer
        _=json.NewEncoder(w).Encode(claims)
    }))
    defer s.Close()
    issuer=s.URL
    v:=verifier{issuer,"gateway","secret","gateway",s.Client()}
    id,err:=v.verify(context.Background(),"valid")
    if err!=nil || id.AccountID!=hash(issuer+"\x00stable-subject")[:32] { t.Fatal("stable identity changed",err) }
    for _,key:=range []string{"sub","email_verified"} {
        old:=claims[key]
        delete(claims,key)
        if _,err:=v.verify(context.Background(),"token"); !errors.Is(err,errMissingClaims) { t.Fatalf("missing %s: %v",key,err) }
        claims[key]=old
    }
    claims["email_verified"]=false
    if _,err:=v.verify(context.Background(),"token"); !errors.Is(err,errEmailUnverified) { t.Fatal("unverified account accepted",err) }
    claims["aud"]="wrong"
    if _,err:=v.verify(context.Background(),"token"); !errors.Is(err,errUnauthorized) { t.Fatal("wrong audience not rejected",err) }
}
