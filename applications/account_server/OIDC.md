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
