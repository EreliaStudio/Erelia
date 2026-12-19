"""Erelia account authority. Local development service, not public production hosting."""
import argparse
import hashlib
import hmac
import json
import os
import re
import secrets
import sqlite3
import time
import threading
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit

SESSION_TTL = 8 * 3600
TICKET_TTL = 30
MAX_BODY = 8192
EMAIL = re.compile(r"[^\s@]+@[^\s@]+\.[^\s@]+")
USERNAME = re.compile(r"[a-z0-9][a-z0-9_-]{2,31}")
HASH_SLOTS = threading.BoundedSemaphore(2)
CHALLENGE = re.compile(r"[0-9a-f]{64}")
PROOF = re.compile(r"[0-9a-f]{64}")


class ApiError(Exception):
    def __init__(self, status, code):
        self.status, self.code = status, code


def digest(value):
    return hashlib.sha256(value.encode()).hexdigest()


def password_hash(password, salt):
    with HASH_SLOTS:
        return hashlib.scrypt(password.encode(), salt=salt, n=2**15, r=8, p=3, maxmem=64*1024*1024)


def token():
    return secrets.token_urlsafe(32)


def field(data, key, maximum=256):
    value = data.get(key)
    if not isinstance(value, str) or not value or len(value) > maximum:
        raise ApiError(400, "invalid_arguments")
    return value


def endpoint(value):
    try:
        parts = urlsplit(value)
        port = parts.port
    except ValueError:
        raise ApiError(400, "invalid_endpoint") from None
    if (parts.scheme not in ("ws", "wss") or not parts.hostname or parts.username is not None
            or parts.password is not None or not port or parts.path not in ("", "/")
            or parts.query or parts.fragment):
        raise ApiError(400, "invalid_endpoint")
    if parts.scheme == "ws" and parts.hostname != "127.0.0.1":
        raise ApiError(400, "secure_endpoint_required")
    host = parts.hostname.lower()
    if ":" in host:
        host = "[" + host + "]"
    return f"{parts.scheme}://{host}:{port}"


class Store:
    def __init__(self, path):
        self.path = path
        with self.db() as conn:
            conn.executescript("""
                CREATE TABLE IF NOT EXISTS accounts (
                    id TEXT PRIMARY KEY, email TEXT UNIQUE NOT NULL, salt BLOB NOT NULL,
                    password BLOB NOT NULL, name TEXT UNIQUE NOT NULL);
                CREATE TABLE IF NOT EXISTS sessions (
                    token TEXT PRIMARY KEY, account TEXT NOT NULL, expires REAL NOT NULL);
                CREATE TABLE IF NOT EXISTS servers (
                    id TEXT PRIMARY KEY, name TEXT NOT NULL, endpoint TEXT UNIQUE NOT NULL,
                    visibility TEXT NOT NULL, secret TEXT NOT NULL);
                CREATE TABLE IF NOT EXISTS tickets (
                    token TEXT PRIMARY KEY, account TEXT NOT NULL, server TEXT NOT NULL,
                    session TEXT NOT NULL, expires REAL NOT NULL);
                CREATE TABLE IF NOT EXISTS direct_tickets (
                    token TEXT PRIMARY KEY, account TEXT NOT NULL, challenge TEXT NOT NULL,
                    session TEXT NOT NULL, expires REAL NOT NULL);
            """)

    @contextmanager
    def db(self):
        conn = sqlite3.connect(self.path, timeout=5)
        conn.row_factory = sqlite3.Row
        try:
            with conn:
                yield conn
        finally:
            conn.close()

    def provision(self, name, address, visibility):
        if not name.strip() or len(name) > 80 or visibility not in ("official", "community", "private"):
            raise ApiError(400, "invalid_server")
        server_id, secret = token(), token()
        with self.db() as conn:
            conn.execute("INSERT INTO servers VALUES (?, ?, ?, ?, ?)",
                         (server_id, name, endpoint(address), visibility, digest(secret)))
        return {"server_id": server_id, "server_secret": secret}

    def authenticate(self, data, register):
        if "username" in data:
            identifier = field(data, "username", 32).strip().lower()
            if not USERNAME.fullmatch(identifier):
                raise ApiError(400, "invalid_credentials_format")
        else:
            identifier = field(data, "email", 254).strip().lower()
            if not EMAIL.fullmatch(identifier):
                raise ApiError(400, "invalid_credentials_format")
        password = field(data, "password", 128)
        if len(password) < 15:
            raise ApiError(400, "invalid_credentials_format")
        if register:
            salt = secrets.token_bytes(16)
            account = secrets.token_hex(16)
            name = "Player-" + account[:12]
            hashed = password_hash(password, salt)
            try:
                with self.db() as conn:
                    conn.execute("INSERT INTO accounts VALUES (?, ?, ?, ?, ?)",
                                 (account, identifier, salt, hashed, name))
            except sqlite3.IntegrityError:
                raise ApiError(409, "registration_unavailable") from None
        else:
            with self.db() as conn:
                row = conn.execute("SELECT * FROM accounts WHERE email=?", (identifier,)).fetchone()
            calculated = password_hash(password, row["salt"] if row else bytes(16))
            if not row or not hmac.compare_digest(calculated, row["password"]):
                raise ApiError(401, "invalid_credentials")
            account, name = row["id"], row["name"]
        session = token()
        with self.db() as conn:
            now = time.time()
            conn.execute("DELETE FROM sessions WHERE expires<=?", (now,))
            conn.execute("DELETE FROM tickets WHERE expires<=?", (now,))
            conn.execute("DELETE FROM direct_tickets WHERE expires<=?", (now,))
            conn.execute("INSERT INTO sessions VALUES (?, ?, ?)",
                         (digest(session), account, now + SESSION_TTL))
        return {"session": session, "name": name, "account_id": account, "username": identifier}

    @staticmethod
    def account(conn, session):
        row = conn.execute("SELECT account FROM sessions WHERE token=? AND expires>?",
                           (digest(session), time.time())).fetchone()
        if not row:
            raise ApiError(401, "invalid_session")
        return row["account"]

    def direct_ticket(self, conn, data, bearer):
        account = self.account(conn, bearer)
        challenge = field(data, "challenge", 64)
        if set(data) != {"challenge"} or not CHALLENGE.fullmatch(challenge):
            raise ApiError(400, "invalid_challenge")
        now = time.time()
        conn.execute("DELETE FROM direct_tickets WHERE expires<=?", (now,))
        value = token()
        conn.execute("INSERT INTO direct_tickets VALUES (?, ?, ?, ?, ?)",
                     (digest(value), account, challenge, digest(bearer), now + TICKET_TTL))
        return {"ticket": value}

    def direct_redeem(self, conn, data):
        # The game server proves knowledge of the secret committed to by its
        # per-connection challenge. The client never receives that secret.
        proof = field(data, "proof", 64)
        value = field(data, "ticket", 43)
        if set(data) != {"proof", "ticket"} or not PROOF.fullmatch(proof):
            raise ApiError(400, "invalid_proof")
        conn.execute("BEGIN IMMEDIATE")
        now = time.time()
        row = conn.execute("""
            SELECT t.account, a.name FROM direct_tickets t
            JOIN accounts a ON a.id=t.account
            JOIN sessions s ON s.token=t.session AND s.expires>?
            WHERE t.token=? AND t.challenge=? AND t.expires>?
        """, (now, digest(value), digest(proof), now)).fetchone()
        if not row:
            raise ApiError(403, "invalid_ticket")
        conn.execute("DELETE FROM direct_tickets WHERE token=?", (digest(value),))
        return {"account_id": row["account"], "name": row["name"]}

    def dispatch(self, path, data, bearer):
        if path in ("/register", "/login"):
            return self.authenticate(data, path == "/register")
        with self.db() as conn:
            if path == "/direct-ticket":
                return self.direct_ticket(conn, data, bearer)
            if path == "/direct-redeem":
                return self.direct_redeem(conn, data)
            if path == "/redeem":
                server_id = field(data, "server_id")
                server = conn.execute("SELECT * FROM servers WHERE id=?", (server_id,)).fetchone()
                if not server or not hmac.compare_digest(server["secret"], digest(bearer)):
                    raise ApiError(403, "invalid_server_credentials")
                ticket = digest(field(data, "ticket"))
                conn.execute("BEGIN IMMEDIATE")
                row = conn.execute("""
                    SELECT t.account, a.name FROM tickets t
                    JOIN accounts a ON a.id=t.account
                    JOIN sessions s ON s.token=t.session AND s.expires>?
                    WHERE t.token=? AND t.server=? AND t.expires>?
                """, (time.time(), ticket, server_id, time.time())).fetchone()
                if not row:
                    raise ApiError(403, "invalid_ticket")
                conn.execute("DELETE FROM tickets WHERE token=?", (ticket,))
                return {"account_id": row["account"], "name": row["name"]}
            account = self.account(conn, bearer)
            if path == "/identity":
                row = conn.execute("SELECT name, email FROM accounts WHERE id=?", (account,)).fetchone()
                if not row:
                    raise ApiError(401, "invalid_session")
                return {"account_id": account, "name": row["name"], "username": row["email"]}
            if path == "/servers":
                return {"servers": [dict(row) for row in conn.execute(
                    "SELECT id,name,endpoint,visibility FROM servers WHERE visibility!='private' ORDER BY name LIMIT 200")]}
            if path == "/resolve":
                row = conn.execute("SELECT id,name,endpoint,visibility FROM servers WHERE endpoint=?",
                                   (endpoint(field(data, "endpoint")),)).fetchone()
                if not row:
                    raise ApiError(404, "unknown_server")
                return dict(row)
            if path == "/ticket":
                server_id = field(data, "server_id")
                if not conn.execute("SELECT 1 FROM servers WHERE id=?", (server_id,)).fetchone():
                    raise ApiError(404, "unknown_server")
                conn.execute("DELETE FROM tickets WHERE expires<=?", (time.time(),))
                value = token()
                conn.execute("INSERT INTO tickets VALUES (?, ?, ?, ?, ?)",
                             (digest(value), account, server_id, digest(bearer), time.time()+TICKET_TTL))
                return {"ticket": value}
            if path == "/logout":
                conn.execute("DELETE FROM tickets WHERE session=?", (digest(bearer),))
                conn.execute("DELETE FROM direct_tickets WHERE session=?", (digest(bearer),))
                conn.execute("DELETE FROM sessions WHERE token=?", (digest(bearer),))
                return {}
            raise ApiError(404, "unknown_route")


class Handler(BaseHTTPRequestHandler):
    def setup(self):
        self.request.settimeout(8)
        super().setup()

    def log_message(self, *_args):
        # Never log credentials, request bodies or tokens.
        pass

    def send_json(self, status, data):
        body = json.dumps(data).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        try:
            size = int(self.headers.get("Content-Length", "0"))
            if not 0 < size <= MAX_BODY:
                raise ApiError(400, "invalid_body")
            data = json.loads(self.rfile.read(size))
            if not isinstance(data, dict):
                raise ApiError(400, "invalid_body")
            bearer = self.headers.get("Authorization", "").removeprefix("Bearer ")
            if len(bearer) > 256:
                raise ApiError(400, "invalid_token")
            if self.path in ("/register", "/login") and not self.server.allow_auth(self.client_address[0]):
                raise ApiError(429, "rate_limited")
            result = self.server.store.dispatch(self.path, data, bearer)
            self.send_json(200, result)
        except ApiError as exc:
            self.send_json(exc.status, {"error": exc.code})
        except (ValueError, UnicodeError):
            self.send_json(400, {"error": "invalid_body"})
        except sqlite3.Error:
            self.send_json(503, {"error": "storage_unavailable"})


class AccountServer(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, address, store):
        super().__init__(address, Handler)
        self.store = store
        self.auth_lock = threading.Lock()
        self.auth_attempts = {}
        self.slots = threading.BoundedSemaphore(32)

    def allow_auth(self, address):
        with self.auth_lock:
            now = time.monotonic()
            self.auth_attempts = {ip: (start, count) for ip, (start, count) in self.auth_attempts.items()
                                  if now - start < 60}
            start, count = self.auth_attempts.get(address, (now, 0))
            if count >= 30:
                return False
            self.auth_attempts[address] = (start, count+1)
            return True

    def process_request(self, request, client_address):
        if not self.slots.acquire(blocking=False):
            self.shutdown_request(request)
            return
        try:
            super().process_request(request, client_address)
        except BaseException:
            self.slots.release()
            raise

    def process_request_thread(self, request, client_address):
        try:
            super().process_request_thread(request, client_address)
        finally:
            self.slots.release()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--db", default="accounts.sqlite3")
    commands = parser.add_subparsers(dest="command", required=True)
    serve = commands.add_parser("serve")
    serve.add_argument("--port", type=int, default=8080)
    add = commands.add_parser("add-server")
    add.add_argument("--name", required=True)
    add.add_argument("--endpoint", required=True)
    add.add_argument("--visibility", choices=("official", "community", "private"), required=True)
    args = parser.parse_args()
    os.umask(0o077)
    store = Store(args.db)
    if args.command == "add-server":
        print(json.dumps(store.provision(args.name, args.endpoint, args.visibility)))
    else:
        with AccountServer(("127.0.0.1", args.port), store) as server:
            print(f"ACCOUNT_READY {args.port}", flush=True)
            server.serve_forever()


if __name__ == "__main__":
    main()
