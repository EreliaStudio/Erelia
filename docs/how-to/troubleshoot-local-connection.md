# How to diagnose a local Erelia connection

Run the following checks in the **same PowerShell terminal** that will launch
the game server. Do not print or share the server secret.

## Check the account authority and local credentials

```powershell
Test-NetConnection 127.0.0.1 -Port 8080
[bool]$env:ERELIA_SERVER_ID
[bool]$env:ERELIA_SERVER_SECRET
```

TCP connectivity must be true and both variables must return True. A variable
set in a different PowerShell window is not inherited automatically. Set them
using the [game-server guide](run-game-server-windows.md).

## Verify server credentials without a real ticket

```powershell
try {
    Invoke-RestMethod `
        -Uri 'http://127.0.0.1:8080/redeem' `
        -Method Post `
        -Headers @{ Authorization = "Bearer $env:ERELIA_SERVER_SECRET" } `
        -ContentType 'application/json' `
        -Body (@{
            server_id = $env:ERELIA_SERVER_ID
            ticket = 'diagnostic'
        } | ConvertTo-Json)
} catch {
    if ($_.ErrorDetails.Message) {
        $_.ErrorDetails.Message
    } else {
        $_.Exception.Message
    }
}
```

The deliberately fake ticket should be rejected.

| Result | Meaning / action |
| --- | --- |
| `invalid_ticket` | Expected: the server ID and secret were accepted. |
| `invalid_arguments` | Required field missing or malformed, e.g. empty server ID. Check both variables. |
| `invalid_server_credentials` | ID/secret mismatch or unknown ID. Verify the original registration and database. |
| `storage_unavailable` | Account database error. Inspect the authority console and database location. |
| Connection failure | Authority not listening on the configured address/port. |

This check validates the credentials of the current terminal, not the environment
of a previously launched server process. Restart that process after fixing its
environment.

## Common startup and join errors

- `the following arguments are required: command`: start the Python authority
  with `python.exe .\account_server.py --db accounts.sqlite3 serve` from its
  original database directory.
- `Server credentials and a loopback listener are required`: set both server
  environment variables and use `--bind=127.0.0.1`.
- `Ticket rejected or authority unavailable`: the game server could not redeem
  the ticket. Verify the authority URL and credentials, restart the game server,
  return to server selection and request a new join. Tickets expire after 30
  seconds and are single-use.
- `Listen failed`: check whether another process is already listening on 8765
  with `Get-NetTCPConnection -LocalPort 8765 -State Listen`.
- Missing server from directory: confirm the server was registered as official
  or community in the database used by the running authority. Private servers
  must be added by their registered endpoint.
- Content mismatch: use client and server packages from the same CI revision;
  keep their full content directories.

Never re-register an existing endpoint or delete a database merely to resolve
a ticket error. Keep matching original credentials and database backups.
