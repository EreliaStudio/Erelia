# Erelia Account Server (OIDC gateway)

The Go executable is an independent HTTP service. Keycloak owns passwords, registration, verification, recovery and sessions; PostgreSQL persists identity data. This gateway issues and consumes short-lived game tickets. No game server registry is required. Neither Godot application receives an OIDC confidential client secret.

## Development and deployment

Build from this directory's `gateway` folder with `go build -o EreliaAccountServer .` (Windows: `EreliaAccountServer.exe`). CI produces both native binaries. Copy the supplied gateway configuration as `config.json` beside the executable or pass `--config=/absolute/path/config.json`. Set the environment variable named by `secret_environment` to the confidential client secret. The sample config targets loopback development, not public hosting.

For a Linux VPS, use the included Compose file to start Keycloak and PostgreSQL. Supply strong unique values for `POSTGRES_PASSWORD`, `KEYCLOAK_ADMIN_USERNAME`, `KEYCLOAK_ADMIN_PASSWORD`, `ERELIA_OIDC_CLIENT_SECRET` and an HTTPS URL for `OIDC_HOSTNAME`. Run `docker compose up -d` from the deployment directory. Configure an HTTPS reverse proxy for the identity hostname (loopback port 8081) and the account gateway hostname (loopback port 8080); use a trusted certificate and overwrite forwarded headers. Keep the database and administration interface private. Configure SMTP in the realm and test email verification and password recovery before public use. The realm import is initial setup only: subsequent configuration changes must be applied through Keycloak administration, not by deleting the database. Back up PostgreSQL and preserve the realm issuer URL when moving infrastructure. Change gateway config and restart the executable; no recompilation.

The example realm defines the public `erelia-client` with authorization code + S256 PKCE and an exact loopback callback, plus confidential `erelia-gateway` with audience mapping. A future website should use a separate OIDC client with its own exact HTTPS redirect URIs.

## Protocol

- POST /identity with an OIDC access token as bearer, empty JSON object: verified account identity.
- POST /direct-ticket with the same bearer and a connection challenge: 30-second single-use opaque ticket.
- POST /direct-redeem with ticket and proof: atomically consumes a matching ticket, then revalidates the access token with Keycloak.
- GET /healthz: process liveness only; it does not prove identity-provider readiness.

The gateway stores bounded transient tickets in memory; restart invalidates pending tickets. A failed introspection is fail-closed. Tickets bind to an individual connection. Remote game connections must still use TLS. Game servers never receive an account password or access token.

The ID derives from issuer and subject. Existing Python account IDs are not equivalent. Before a production migration, back up legacy accounts and every world database, establish an administrator-verified one-to-one mapping from old IDs to Keycloak subjects, migrate the corresponding player records transactionally, and validate recovery. Never link by an unverified email. No production migration is automated by this increment.

The old Python service remains temporarily for existing integration fixtures while Godot migrates to the new protocol. This is not a completed replacement or a production readiness claim.

References: RFC 8252, RFC 9700, https://www.keycloak.org/server/hostname and https://www.keycloak.org/server/reverseproxy.

## Windows local installation and update

Extract the entire Windows ZIP, stop any previous account gateway, then run
`Unblock-File .\install.ps1` and `.\install.ps1 -MailMode Smtp` in PowerShell.
Choose your verified sender, authenticated SMTP host, port and TLS mode.
For Brevo, use `smtp-relay.brevo.com`, port 587 and `StartTls`, or port 465
and `ImplicitTls`, using your SMTP login and SMTP key (not your account password).
Do not share SMTP keys. Sender/domain verification is handled by the provider.
The installer uses Windows DPAPI for the SMTP password and keeps the original
database and gateway credentials unchanged. Run the same script at subsequent
starts; use `-ConfigureMail` to replace the saved SMTP configuration or
`-MailMode Mailpit` for local-only test messages. Real SMTP delivery must be
verified by registering/recovering a real test account.
The local gateway and identity hostname remain loopback-only: verification links
can be followed only on the same machine. Public deployments require HTTPS and
the separately configured external issuer.

The imported realm now includes the Keycloak 26 `basic` default scope because it
supplies `sub`, and the optional `offline_access` scope. On existing installs
the script assigns these scopes through the admin REST API, without deleting
the realm, recreating users, changing their subjects or rotating secrets.
An authentication attempt issued before that repair must be repeated.
For non-Windows deployments, manually add `basic` as a default client scope
and `offline_access` as an optional client scope of `erelia-client` in Keycloak.

The Windows client offers opt-in **Keep me signed in on this device**. It still
uses the system browser and authorization-code S256 PKCE for the first login.
Only the offline refresh token is stored, protected by Windows DPAPI and
namespaced by issuer, client and gateway. On startup it refreshes and validates
the identity against the gateway before opening the main menu. Explicit logout
deletes the local encrypted token and attempts server-side token revocation.
Keycloak offline session expiry/revocation still applies; no plaintext fallback
is enabled on other operating systems. Do not select this option on shared PCs.

## Offline single-player mode

Choose **Play offline** from the main login page. No account registration,
server ticket, network identity or account gateway is needed. Local
worlds can be resumed in either mode: offline lists all worlds on the current
device, and signed-in play lists the account's worlds and offline-created
worlds. The original persistent player key stays the same, preserving progress.
Other accounts' private worlds are not exposed in the signed-in menu. The
normal authoritative game server process is still started locally
and listens on a dynamic loopback port. A random launch capability is consumed
from its local control directory, then used for a challenge-bound HMAC handshake.
The server accepts exactly one local owner; all other joins (including online
tickets) fail with `offline_mode`. Dedicated online servers cannot enable this
mode without a private local launch, and online identities are never given to
offline players on remote servers. The online menu is unavailable until returning to sign in.
