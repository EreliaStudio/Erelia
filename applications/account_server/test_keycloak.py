"""Integration with the shipped Keycloak version and the native Go gateway.
Uses disposable database/users and the real public authorization-code PKCE flow.
Never prints access tokens, credentials or email verification links.
"""
import base64
import hashlib
import http.cookiejar
import json
import os
import secrets
import subprocess
import time
import urllib.error
import urllib.parse
import urllib.request
from html.parser import HTMLParser
from pathlib import Path

BASE = "http://127.0.0.1:8081"
ISSUER = BASE + "/realms/erelia"
GATEWAY = "http://127.0.0.1:8080"
ADMIN = BASE + "/admin/realms/erelia"
REDIRECT = "http://127.0.0.1:53682/callback"
ROOT = Path(__file__).resolve().parent


def request(url, data=None, bearer=None, form=False, method=None, basic=None):
    headers = {}
    if bearer:
        headers["Authorization"] = "Bearer " + bearer
    if basic:
        headers["Authorization"] = "Basic " + base64.b64encode(basic.encode()).decode()
    if data is not None:
        headers["Content-Type"] = "application/x-www-form-urlencoded" if form else "application/json"
        data = (urllib.parse.urlencode(data) if form else json.dumps(data)).encode()
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=15) as res:
            body = res.read()
            return res.status, json.loads(body) if body else {}
    except urllib.error.HTTPError as error:
        return error.code, {}


def expect(url, status=200, **kwargs):
    actual, value = request(url, **kwargs)
    assert actual == status, f"{urllib.parse.urlsplit(url).path}: {actual}, expected {status}"
    return value


def wait(url):
    deadline = time.monotonic() + 180
    while time.monotonic() < deadline:
        try:
            if request(url)[0] == 200:
                return
        except (OSError, ValueError):
            pass
        time.sleep(2)
    raise RuntimeError("Service readiness timed out")


class LoginForm(HTMLParser):
    def __init__(self):
        super().__init__()
        self.action = None
        self.hidden = {}
        self.in_login = False

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if tag == "form" and attrs.get("id") == "kc-form-login":
            self.action = attrs.get("action")
            self.in_login = True
        if self.in_login and tag == "input" and attrs.get("type") == "hidden" and attrs.get("name"):
            self.hidden[attrs["name"]] = attrs.get("value", "")

    def handle_endtag(self, tag):
        if tag == "form":
            self.in_login = False


class Callback(Exception):
    pass


class RedirectHandler(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        if newurl.startswith(REDIRECT + "?"):
            raise Callback(newurl)
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def login(username, password, remember=False):
    state = secrets.token_urlsafe(32)
    verifier = secrets.token_urlsafe(48)
    challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).decode().rstrip("=")
    policy = http.cookiejar.DefaultCookiePolicy(secure_protocols=("https", "wss", "http"))
    browser = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar(policy)), RedirectHandler())
    url = ISSUER + "/protocol/openid-connect/auth?" + urllib.parse.urlencode({
        "client_id": "erelia-client", "response_type": "code", "redirect_uri": REDIRECT,
        "scope": "openid profile email" + (" offline_access" if remember else ""), "state": state, "code_challenge": challenge,
        "code_challenge_method": "S256", "prompt": "login",
    })
    with browser.open(url, timeout=15) as response:
        form = LoginForm()
        form.feed(response.read().decode())
        referer = response.url
    assert form.action and form.action.startswith(ISSUER + "/"), "Login form missing or unexpected origin"
    try:
        fields = {**form.hidden, "username": username, "password": password}
        post = urllib.request.Request(form.action, urllib.parse.urlencode(fields).encode(), headers={
            "Origin": BASE, "Referer": referer, "Content-Type": "application/x-www-form-urlencoded",
        })
        browser.open(post, timeout=15).close()
    except Callback as cb:
        query = urllib.parse.parse_qs(urllib.parse.urlsplit(str(cb)).query)
    except urllib.error.HTTPError as error:
        # Fixed category only: HTML may contain session details.
        body = error.read().decode(errors="replace").lower()
        reason = next((x for x in ("cookie not found", "invalid code", "expired", "invalid username", "unexpected error", "invalid request") if x in body), "unclassified")
        raise AssertionError(f"Keycloak login form returned {error.code}: {reason}") from None
    else:
        raise AssertionError("Login did not return authorization code")
    assert query.get("state") == [state] and query.get("iss") == [ISSUER] and "code" in query
    tokens = expect(ISSUER + "/protocol/openid-connect/token", form=True, data={
        "grant_type": "authorization_code", "client_id": "erelia-client", "redirect_uri": REDIRECT,
        "code_verifier": verifier, "code": query["code"][0],
    })
    return tokens


def claims(token):
    payload = token.split(".")[1]
    return json.loads(base64.urlsafe_b64decode(payload + "=" * (-len(payload) % 4)))


def main():
    wait(ISSUER + "/.well-known/openid-configuration")
    wait(GATEWAY + "/healthz")
    admin = expect(BASE + "/realms/master/protocol/openid-connect/token", form=True, data={
        "grant_type": "password", "client_id": "admin-cli", "username": os.environ["KEYCLOAK_ADMIN_USERNAME"],
        "password": os.environ["KEYCLOAK_ADMIN_PASSWORD"],
    })["access_token"]
    client = expect(ADMIN + "/clients?clientId=erelia-client", bearer=admin)[0]
    scope = next(x for x in expect(ADMIN + "/client-scopes", bearer=admin) if x["name"] == "basic")
    uri = f"{ADMIN}/clients/{client['id']}/default-client-scopes/{scope['id']}"
    username = "auth-integration-" + secrets.token_hex(5)
    password = secrets.token_urlsafe(24)
    expect(ADMIN + "/users", status=201, bearer=admin, data={
        "username": username, "email": username + "@example.test", "firstName": "Auth", "lastName": "Test",
        "enabled": True, "emailVerified": True, "credentials": [{"type": "password", "value": password, "temporary": False}],
    })
    subject = expect(ADMIN + "/users?username=" + username + "&exact=true", bearer=admin)[0]["id"]
    # Reproduce the old realm's missing basic scope on a disposable account.
    expect(uri, status=204, bearer=admin, method="DELETE")
    old = login(username, password)["access_token"]
    assert not claims(old).get("sub"), "Old realm did not reproduce missing subject"
    assert request(GATEWAY + "/identity", bearer=old, data={})[0] != 200, "Missing subject was accepted"
    print("OLD_REALM_MISSING_SUB_REPRODUCED", flush=True)
    subprocess.run(["pwsh", "-NoProfile", "-File", str(ROOT / "test_auth_setup.ps1"), "-Live"], check=True, timeout=90)
    # Exercise Keycloak's real mail sender without delivering external messages.
    mail_user = username + "-mail"
    mail_address = mail_user + "@example.test"
    expect(ADMIN + "/users", status=201, bearer=admin, data={
        "username": mail_user, "email": mail_address, "firstName": "Mail", "lastName": "Test",
        "enabled": True, "emailVerified": False,
    })
    mail_subject = expect(ADMIN + "/users?username=" + mail_user + "&exact=true", bearer=admin)[0]["id"]
    wait("http://127.0.0.1:8025/api/v1/info")
    expect(ADMIN + "/users/" + mail_subject + "/send-verify-email", status=204, bearer=admin, method="PUT")
    deadline = time.monotonic() + 30
    while time.monotonic() < deadline:
        messages = expect("http://127.0.0.1:8025/api/v1/messages").get("messages", [])
        if any(any(recipient.get("Address") == mail_address for recipient in message.get("To", [])) for message in messages):
            break
        time.sleep(1)
    else:
        raise AssertionError("Keycloak verification email not delivered to local SMTP")
    print("KEYCLOAK_VERIFICATION_EMAIL_DELIVERED", flush=True)
    tokens = login(username, password, remember=True)
    assert claims(tokens["refresh_token"]).get("typ") == "Offline", "Remembered session did not receive an offline token"
    token = tokens["access_token"]
    assert claims(token)["sub"] == subject, "Migration did not preserve the account subject"
    identity = expect(GATEWAY + "/identity", bearer=token, data={})
    expected_id = hashlib.sha256((ISSUER + "\x00" + subject).encode()).hexdigest()[:32]
    assert identity["account_id"] == expected_id
    proof = secrets.token_hex(32)
    ticket = expect(GATEWAY + "/direct-ticket", bearer=token,
                    data={"challenge": hashlib.sha256(proof.encode()).hexdigest()})["ticket"]
    redeemed = expect(GATEWAY + "/direct-redeem", data={"ticket": ticket, "proof": proof})
    assert redeemed == identity
    expect(GATEWAY + "/direct-redeem", status=403, data={"ticket": ticket, "proof": proof})
    refreshed = expect(ISSUER + "/protocol/openid-connect/token", form=True, data={
        "grant_type": "refresh_token", "client_id": "erelia-client", "refresh_token": tokens["refresh_token"],
    })
    assert expect(GATEWAY + "/identity", bearer=refreshed["access_token"], data={}) == identity
    expect(GATEWAY + "/identity", status=401, bearer="not-a-token", data={})
    expect(GATEWAY + "/identity", status=401, bearer=tokens["refresh_token"], data={})
    # Explicit revocation must fail closed.
    expect(ISSUER + "/protocol/openid-connect/revoke", form=True, data={
        "client_id": "erelia-client", "token": refreshed["access_token"], "token_type_hint": "access_token",
    })
    expect(GATEWAY + "/identity", status=401, bearer=refreshed["access_token"], data={})
    print("KEYCLOAK_PKCE_GATEWAY_INTEGRATION_PASSED", flush=True)


if __name__ == "__main__":
    main()
