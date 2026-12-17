# How to run the legacy Python development account fixture (Windows)

For the native `EreliaAccountServer.exe` (OIDC gateway), use
[the gateway setup guide](../../applications/account_server/OIDC.md). The
following is only for the existing Python development fixtures.

## Prerequisites

Install Python 3.11 or newer. Extract the account-server artifact completely.
The examples use Windows PowerShell 5.1 and the default Downloads location.
Adjust the path if you extracted the archive elsewhere. Use the same database
for provisioning, startup and all subsequent restarts.

```powershell
$accountDir = Join-Path $HOME 'Downloads\EreliaAccountServer-Dev-Python'
Set-Location $accountDir
python.exe --version
$db = Join-Path $accountDir 'accounts.sqlite3'
```

## Register a game server (once)

Skip this command if the endpoint is already registered. Keep the original
server ID and secret; an existing endpoint cannot be provisioned again. The
database stores only a hash of the secret, so it cannot recover a lost secret.
Do not delete the database to fix a login problem.

```powershell
$server = python.exe .\account_server.py --db "$db" add-server --name "Local Erelia" --endpoint ws://127.0.0.1:8765 --visibility official | ConvertFrom-Json
```

Save the returned `server_id` and `server_secret` in a password manager or another
private location. To inspect them locally, use `$server` (never paste its output
into a ticket, chat or screenshot). The server ID is not a password; the server
secret must never be given to players. Do not execute this step on each restart.

## Start the account service (every session)

```powershell
python.exe .\account_server.py --db "$db" serve --port 8080
```

Expected output:

```text
ACCOUNT_READY 8080
```

Keep this terminal open. Stop the service with Ctrl+C after stopping the game
server. Start it again with the same database to retain accounts and server
registrations. Never copy a live SQLite database without using its backup API.

## Verify the service

In another PowerShell terminal:

```powershell
Test-NetConnection 127.0.0.1 -Port 8080
```

`TcpTestSucceeded : True` confirms TCP connectivity, not authentication.
Continue with the game-server HOWTO in the repository.

If Python reports that a command is required, use the `serve` subcommand.
If the address is already in use, inspect the existing listener with
`Get-NetTCPConnection -LocalPort 8080 -State Listen`; do not start a second
authority against a different database.

## Existing installations

Reuse the database that was used to register the original server. If it was
created in a different working directory, set `$db` to that existing file's
absolute path instead of creating a fresh database. Keep both the database
and the matching server credentials when upgrading.

This setup is loopback-only. Public deployment requires separate HTTPS/WSS
reverse proxies and operational hardening.
