# Erelia Account Server (v0.0.2)

Python 3.11+ standard library, SQLite, no runtime dependencies. This is a local integration milestone, not a public-ready authentication service. The authority binds only to 127.0.0.1. For remote use, an HTTPS reverse proxy with a publicly trusted certificate must terminate TLS and forward to this loopback service. Game servers likewise require a WSS reverse proxy for remote clients. Do not expose plaintext endpoints externally.

## Local setup

See the repository [Windows HOWTO guides](../../docs/how-to/README.md) for step-by-step commands and troubleshooting. The commands below also work from the standalone archive.

Run these commands from the repository root (or use account_server.py from the account service artifact):

    python applications/account_server/account_server.py --db accounts.sqlite3 add-server --name "Official 01" --endpoint ws://127.0.0.1:8765 --visibility official
    python applications/account_server/account_server.py --db accounts.sqlite3 add-server --name "Friends World" --endpoint ws://127.0.0.1:8766 --visibility private
    python applications/account_server/account_server.py --db accounts.sqlite3 serve

The provisioning command prints a unique server ID and secret once. Set ERELIA_SERVER_ID and ERELIA_SERVER_SECRET on each game server process to its own values. Do not give either secret to players. ERELIA_ACCOUNT_URL defaults to http://127.0.0.1:8080. The game server binds to loopback; use -- --server --port=8765 for Godot source, or --headless -- --port=8765 for the exported dedicated server. Run the client separately with the same account URL, but no server credentials. Register in-game with a username (3–32 letters, digits, underscores or hyphens) and a password of at least 15 characters; email-based requests remain accepted for compatibility. Private endpoints can be added manually by IP:port (loopback only without WSS), or by their registered WSS URL.

## Contract

POST JSON endpoints /register, /login, /identity, /servers, /resolve, /ticket, /direct-ticket, /direct-redeem, /redeem, /logout. Client sessions expire after 8 hours; join tickets expire after 30 seconds and are bound to one registered server. Redeem requires the server's own bearer secret and atomically deletes the ticket. A game server only receives account_id and generated public name. Passwords are salted scrypt hashes; opaque tokens and server credentials are hashed at rest. The account session stays in client memory; game data belongs to each game server. Private listing hides a server from the public directory; it does not implement access control. The account authority administrator provisions endpoints; endpoint ownership verification, self-service registration of servers, server heartbeat, invitation/access policy, email verification, password reset, session refresh/revocation propagation, TLS deployment, account-level abuse protections and operations hardening remain future work.

The client receives the canonical endpoint from the trusted account authority, not from an unverified game server. The game server rejects all requests except session.join before authentication. New tickets are required for reconnection or changing servers; no authentication bypass exists.

The Python HTTP service is intentionally a bounded local test implementation, not a hardened public web server. The account server is authoritative and its database and secrets must be protected. Run the automated tests before shipping. Password storage reference: https://cheatsheetseries.owasp.org/cheatsheets/Password_Storage_Cheat_Sheet.html
