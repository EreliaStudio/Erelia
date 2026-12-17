# How to run Erelia locally (Windows)

Use the client, game-server and account-server archives from the same
commit (game and account workflows run separately). This guide uses the legacy
Python development account fixture; for the native OIDC gateway, see
[Account Server setup](../../applications/account_server/OIDC.md). Extract each archive completely; do not move an executable
away from its installed content or native libraries.

## 1. Start the account authority

Follow [Run the account server](run-account-server-windows.md). Keep that
PowerShell terminal open and use the registered endpoint
`ws://127.0.0.1:8765`.

## 2. Configure and start the game server

Open a second Windows PowerShell terminal. Use the exact ID and secret returned
during the one-time registration, not example values. Environment variables
set with `$env:` are process-local and must be set again in a new terminal.
The following prompts avoid putting the secret directly in command history.

```powershell
$gameDir = Join-Path $HOME 'Downloads\EreliaServer-Windows-x64'
Set-Location $gameDir
$env:ERELIA_SERVER_ID = Read-Host 'Registered server ID'
$secret = Read-Host 'Registered server secret' -AsSecureString
$env:ERELIA_SERVER_SECRET = [System.Net.NetworkCredential]::new('', $secret).Password
Remove-Variable secret
$env:ERELIA_ACCOUNT_URL = 'http://127.0.0.1:8080'
```

Before launching, verify the credentials as described in the
[troubleshooting guide](troubleshoot-local-connection.md).

```powershell
.\EreliaServer.exe --headless -- --port=8765 --bind=127.0.0.1
```

Expected output:

```text
SERVER_READY 127.0.0.1:8765
```

The Windows executable may return control to PowerShell while its process
continues running. Check `Test-NetConnection 127.0.0.1 -Port 8765` if unsure.
SERVER_READY confirms the listener is ready, not that its credentials are valid.

## 3. Start the client

In a third terminal (or open the executable directly):

```powershell
Set-Location (Join-Path $HOME 'Downloads\EreliaClient-Windows-x64')
$env:ERELIA_ACCOUNT_URL = 'http://127.0.0.1:8080'
.\EreliaClient.exe
```

Register with an email and a password of 15 to 128 characters, or log in with
an existing account. Select **Local Erelia** and click **Join server**.
Click the terrain view, move with ZQSD/WASD, jump with Space, orbit with the
middle mouse button and zoom with the wheel. F5 switches first/third person;
F7 switches between textured terrain and collision geometry only. A second client needs a different
account to join the same server.

## 4. Stop and restart

Close the clients, then stop the game server using its console (Ctrl+C if
available), then stop the account authority with Ctrl+C. If the Windows game
server is detached, identify the process listening on port 8765:

```powershell
Get-NetTCPConnection -LocalPort 8765 -State Listen | Select-Object LocalAddress, LocalPort, OwningProcess
```

Inspect the returned PID with `Get-Process -Id <PID>`. If no normal shutdown
is available, use `Stop-Process -Id <PID>` only for the confirmed Erelia server;
this is an abrupt stop, not a graceful shutdown. Do not terminate an unrelated
process.

Restart the account authority using its existing database, then repeat step 2
with the same credentials. Do not register a new server every time.
World state defaults to Godot's `user://servers/<hash-of-server-id>/world-state.sqlite3`.
Keep the same server ID and state when upgrading. Do not delete the state or
change its seed to troubleshoot authentication.

These commands are for local testing, not public hosting.


## Optional streaming distance

Set these variables in the game-server terminal before launching. The defaults
are 2 horizontal chunks and 1 vertical chunk. Bounds prevent unbounded requests.

```powershell
$env:ERELIA_STREAM_RADIUS_XZ = '3'
$env:ERELIA_STREAM_RADIUS_Y = '1'
```

Horizontal radius must be 1–4, vertical radius 1–2. Larger radii increase memory,
geometry generation and network traffic. Changing these settings does not change
the world seed or saved terrain.
