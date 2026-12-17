#requires -Version 5.1
<#
.SYNOPSIS
    Installs and starts the Erelia local development authentication stack.
.DESCRIPTION
    Place this file next to EreliaAccountServer.exe and config.json in the
    extracted Windows package. Run again to start the same installation.
    Docker and WSL may require administrator approval, first-run setup or reboot.
    All published ports are loopback-only. Never use this for public hosting.
#>
[CmdletBinding()]
param(
    [ValidateSet('Auto','Mailpit','Smtp')][string]$MailMode = 'Auto',
    [switch]$ConfigureMail
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$root = $PSScriptRoot
$exe = Join-Path $root 'EreliaAccountServer.exe'
$configFile = Join-Path $root 'config.json'
$deployment = Join-Path $root 'deployment'
$composeFile = Join-Path $deployment 'compose.yaml'
$realmFile = Join-Path $deployment 'erelia-realm.json'
$project = 'erelia-account-local'
$identityUrl = 'http://127.0.0.1:8081'
$issuer = "$identityUrl/realms/erelia"
$stateDir = Join-Path $env:LOCALAPPDATA 'Erelia\AccountServer\local-auth'
$stateFile = Join-Path $stateDir 'credentials.json'
$overrideFile = Join-Path $stateDir 'compose.local.yaml'
$mailSettingsFile = Join-Path $stateDir 'smtp.json'
$setupFile = Join-Path $root 'auth_setup.ps1'

function New-Secret {
    $bytes = New-Object byte[] 32
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    return ([BitConverter]::ToString($bytes).Replace('-', '').ToLowerInvariant())
}

function Protect-Secret([string]$value) {
    return (ConvertFrom-SecureString (ConvertTo-SecureString $value -AsPlainText -Force))
}

function Read-Secret([string]$value) {
    return (New-Object System.Net.NetworkCredential('', (ConvertTo-SecureString $value))).Password
}

function Find-Docker {
    $cmd = Get-Command docker.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $candidate = Join-Path $env:ProgramFiles 'Docker\Docker\resources\bin\docker.exe'
    if (Test-Path -LiteralPath $candidate) { return $candidate }
    return $null
}

function Test-Docker {
    if (-not $script:docker) { return $false }
    try {
        $os = & $script:docker info --format '{{.OSType}}' 2>$null
        if ($LASTEXITCODE -eq 0 -and $os -eq 'linux') { return $true }
    } catch { }
    return $false
}

function Invoke-Compose {
    & $script:docker compose --project-name $project --project-directory $deployment -f $composeFile -f $overrideFile @args
    if ($LASTEXITCODE -ne 0) { throw "Docker Compose failed (exit $LASTEXITCODE)." }
}

function Wait-Http([string]$url, [int]$seconds) {
    $deadline = (Get-Date).AddSeconds($seconds)
    do {
        try {
            return (Invoke-RestMethod -Uri $url -TimeoutSec 5)
        } catch { Start-Sleep -Seconds 3 }
    } while ((Get-Date) -lt $deadline)
    throw "Timeout waiting for $url."
}

$managedVariables = @('POSTGRES_PASSWORD','KEYCLOAK_ADMIN_USERNAME','KEYCLOAK_ADMIN_PASSWORD','ERELIA_OIDC_CLIENT_SECRET','OIDC_HOSTNAME')
$previousEnvironment = @{}
foreach ($name in $managedVariables) {
    $previousEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
}

try {
    foreach ($path in @($exe, $configFile, $composeFile, $realmFile, $setupFile)) {
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
            throw "Missing $path. Extract the complete Windows account-server package."
        }
    }

    . $setupFile
    $config = Get-Content -LiteralPath $configFile -Raw | ConvertFrom-Json
    if ($config.development -ne $true -or $config.listen -ne '127.0.0.1:8080' -or
        $config.issuer -ne $issuer -or $config.client_id -ne 'erelia-gateway' -or
        $config.audience -ne 'erelia-gateway' -or
        $config.secret_environment -ne 'ERELIA_OIDC_CLIENT_SECRET') {
        throw 'This installer only supports the supplied loopback development config.json. No configuration was overwritten.'
    }

    if (Get-NetTCPConnection -LocalPort 8080 -State Listen -ErrorAction SilentlyContinue) {
        throw 'Port 8080 is already in use. Stop the previous EreliaAccountServer with Ctrl+C, then rerun.'
    }

    Write-Host '[1/5] Checking Docker Desktop (Linux containers)...'
    $script:docker = Find-Docker
    if (-not (Test-Docker)) {
        $desktop = Join-Path $env:ProgramFiles 'Docker\Docker\Docker Desktop.exe'
        if (-not (Test-Path -LiteralPath $desktop)) {
            $winget = Get-Command winget.exe -ErrorAction SilentlyContinue
            if (-not $winget) { throw 'WinGet is unavailable. Install Docker Desktop from https://www.docker.com/products/docker-desktop/ and rerun.' }

            # WSL setup may require a reboot. Do not try to automate that reboot.
            $wsl = Get-Command wsl.exe -ErrorAction SilentlyContinue
            $wslReady = $false
            if ($wsl) {
                try { & $wsl.Source --status *> $null; $wslReady = ($LASTEXITCODE -eq 0) } catch { }
            }
            if (-not $wslReady) {
                Write-Host 'WSL 2 setup requires administrator approval.'
                $setup = Start-Process -FilePath 'wsl.exe' -ArgumentList '--install','--no-distribution' -Verb RunAs -Wait -PassThru
                if ($setup.ExitCode -notin @(0, 3010)) { throw "WSL installation failed (exit $($setup.ExitCode))." }
                throw 'WSL setup requested. Restart Windows if prompted, then rerun this script.'
            }
            & $winget.Source install --id Docker.DockerDesktop --exact --source winget
            if ($LASTEXITCODE -ne 0) { throw "Docker Desktop installation did not complete (exit $LASTEXITCODE). Rerun after completing setup." }
        }
        if (Test-Path -LiteralPath $desktop) {
            if (-not (Get-Process -Name 'Docker Desktop' -ErrorAction SilentlyContinue)) {
                Start-Process -FilePath $desktop
            }
        }
        Write-Host 'Waiting for Docker. Complete any Desktop first-run prompts.'
        $deadline = (Get-Date).AddMinutes(5)
        do {
            $script:docker = Find-Docker
            if (Test-Docker) { break }
            Start-Sleep -Seconds 5
        } while ((Get-Date) -lt $deadline)
        if (-not (Test-Docker)) {
            throw 'Docker Linux engine is not ready. Open Docker Desktop, accept required prompts, enable the WSL 2 backend, and restart Windows if requested.'
        }
    }
    & $script:docker compose version
    if ($LASTEXITCODE -ne 0) { throw 'Docker Compose v2 is required.' }

    Write-Host '[2/5] Loading persistent local credentials...'
    if (-not (Test-Path -LiteralPath $stateFile)) {
        $volumes = & $script:docker volume ls --format '{{.Name}}'
        if ($LASTEXITCODE -ne 0) { throw 'Unable to inspect Docker volumes.' }
        $oldVolumes = @($volumes | Where-Object { $_ -like '*_account-database' })
        if ($oldVolumes.Count -gt 0) {
            throw 'An account-database volume already exists but this installer has no saved credentials. Preserve it; recover its original credentials or use a separate Docker environment. No volume was changed.'
        }
        New-Item -ItemType Directory -Path $stateDir -Force | Out-Null
        $initial = [ordered]@{
            postgres = Protect-Secret (New-Secret)
            admin = Protect-Secret (New-Secret)
            oidc = Protect-Secret (New-Secret)
        }
        $temporary = "$stateFile.tmp"
        $initial | ConvertTo-Json | Set-Content -LiteralPath $temporary -Encoding UTF8
        Move-Item -LiteralPath $temporary -Destination $stateFile
    }
    $saved = Get-Content -LiteralPath $stateFile -Raw | ConvertFrom-Json

    $env:POSTGRES_PASSWORD = Read-Secret $saved.postgres
    $env:KEYCLOAK_ADMIN_USERNAME = 'erelia-admin'
    $env:KEYCLOAK_ADMIN_PASSWORD = Read-Secret $saved.admin
    $env:ERELIA_OIDC_CLIENT_SECRET = Read-Secret $saved.oidc
    $env:OIDC_HOSTNAME = $identityUrl

    # SMTP settings are stored separately from existing account/database secrets.
    # An explicit mode switch or -ConfigureMail replaces only the mail settings.
    $storedMail = $null
    if (Test-Path -LiteralPath $mailSettingsFile) {
        $storedMail = Get-Content -LiteralPath $mailSettingsFile -Raw | ConvertFrom-Json
    }
    if ($MailMode -eq 'Auto') {
        if ($null -ne $storedMail -and -not $ConfigureMail) { $MailMode = $storedMail.mode }
        else {
            $choice = Read-Host 'Mail mode: Smtp (real email) or Mailpit (local test) [Smtp]'
            $MailMode = if ([string]::IsNullOrWhiteSpace($choice)) { 'Smtp' } else { $choice.Trim() }
        }
    }
    if ($MailMode -notin @('Mailpit','Smtp')) { throw 'Select Smtp or Mailpit.' }
    $mailRecord = @{mode=$MailMode}
    if ($MailMode -eq 'Smtp') {
        if ($null -eq $storedMail -or $storedMail.mode -ne 'Smtp' -or $ConfigureMail) {
            $serverName = Read-Host 'SMTP DNS hostname (e.g. smtp-relay.brevo.com)'
            $portText = Read-Host 'SMTP port [587]'
            if ([string]::IsNullOrWhiteSpace($portText)) { $portText = '587' }
            $port = 0
            if (-not [int]::TryParse($portText, [ref]$port)) { throw 'SMTP port must be an integer.' }
            $tlsMode = Read-Host 'TLS mode: StartTls or ImplicitTls [StartTls]'
            if ([string]::IsNullOrWhiteSpace($tlsMode)) { $tlsMode = 'StartTls' }
            $sender = Read-Host 'Verified sender email address'
            $username = Read-Host 'SMTP username'
            $securePassword = Read-Host 'SMTP key/password' -AsSecureString
            $mailRecord = @{ mode='Smtp'; serverName=$serverName; port=$port; tlsMode=$tlsMode;
                sender=$sender; username=$username; password=(ConvertFrom-SecureString $securePassword) }
        } else {
            $mailRecord = @{ mode='Smtp'; serverName=$storedMail.serverName; port=$storedMail.port;
                tlsMode=$storedMail.tlsMode; sender=$storedMail.sender; username=$storedMail.username; password=$storedMail.password }
        }
        $smtp = New-SmtpSettings -Mode Smtp -ServerName $mailRecord.serverName -Port $mailRecord.port -TlsMode $mailRecord.tlsMode -Sender $mailRecord.sender -Username $mailRecord.username -Password (Read-Secret $mailRecord.password)
    } else {
        $smtp = New-SmtpSettings -Mode Mailpit
    }

    # Extend the supplied deployment without changing its realm import or ports.
    # SMTP is reachable only from the internal Compose network; the mailbox UI
    # is published on loopback. Messages never go to real external recipients.
    @'
services:
  mailpit:
    profiles: ["local-mail"]
    image: axllent/mailpit:v1.27.4
    restart: unless-stopped
    ports:
      - "127.0.0.1:8025:8025"
'@ | Set-Content -LiteralPath $overrideFile -Encoding ASCII

    Write-Host "[3/5] Starting PostgreSQL and Keycloak (mail mode: $MailMode)..."
    if ($MailMode -eq 'Mailpit') {
        Invoke-Compose --profile local-mail up -d
    } else {
        Invoke-Compose --profile local-mail stop mailpit
        Invoke-Compose up -d
    }
    $discovery = Wait-Http "$issuer/.well-known/openid-configuration" 600
    if ($discovery.issuer -ne $issuer) { throw 'Keycloak issuer does not match config.json.' }

    Write-Host '[4/5] Verifying the confidential client, migrating the realm and configuring SMTP...'
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes("erelia-gateway:$($env:ERELIA_OIDC_CLIENT_SECRET)")
        $basic = [Convert]::ToBase64String($bytes)
        $probe = Invoke-RestMethod -Method Post -Uri "$issuer/protocol/openid-connect/token/introspect" -Headers @{ Authorization = "Basic $basic" } -ContentType 'application/x-www-form-urlencoded' -Body @{ token = 'erelia-installer-invalid-token'; token_type_hint = 'access_token' } -TimeoutSec 10
        if ($probe.active -ne $false) { throw 'Unexpected introspection response.' }
    } catch {
        throw 'Keycloak rejected the gateway probe. Check the persisted realm and client secret; do not delete the database.'
    }

    try {
        $adminToken = Invoke-RestMethod -Method Post -Uri "$identityUrl/realms/master/protocol/openid-connect/token" -ContentType 'application/x-www-form-urlencoded' -Body @{
            client_id = 'admin-cli'
            grant_type = 'password'
            username = $env:KEYCLOAK_ADMIN_USERNAME
            password = $env:KEYCLOAK_ADMIN_PASSWORD
        } -TimeoutSec 15
        $headers = @{ Authorization = "Bearer $($adminToken.access_token)" }
        $realmUrl = "$identityUrl/admin/realms/erelia"
        $current = Invoke-RestMethod -Uri $realmUrl -Headers $headers -TimeoutSec 15
        if (-not $current.verifyEmail) { throw 'Email verification is disabled in the existing realm.' }
        Set-EreliaBasicScope -RealmUrl $realmUrl -Headers $headers
        Invoke-RestMethod -Method Put -Uri $realmUrl -Headers $headers -ContentType 'application/json' -Body (@{ smtpServer = $smtp } | ConvertTo-Json -Depth 4) -TimeoutSec 15 | Out-Null
        $updated = Invoke-RestMethod -Uri $realmUrl -Headers $headers -TimeoutSec 15
        foreach ($key in @('host','port','from','auth','ssl','starttls')) {
            if ([string]$updated.smtpServer.$key -ne [string]$smtp[$key]) { throw "SMTP setting $key could not be verified." }
        }
        if (-not $updated.verifyEmail) { throw 'Email verification is not enabled.' }
    } catch {
        throw 'Unable to migrate the realm or configure SMTP. Check the existing Keycloak client, basic scope and administrator credentials; no database reset was attempted.'
    }

    # Persist only after the administration API accepted and returned the settings.
    # The password is encrypted by Windows DPAPI for this Windows user.
    $pendingMail = "$mailSettingsFile.tmp"
    $mailRecord | ConvertTo-Json | Set-Content -LiteralPath $pendingMail -Encoding UTF8
    if (Test-Path -LiteralPath $mailSettingsFile) {
        $backupMail = "$mailSettingsFile.previous"
        [IO.File]::Replace($pendingMail, $mailSettingsFile, $backupMail)
        Remove-Item -LiteralPath $backupMail -Force -ErrorAction SilentlyContinue
    } else { Move-Item -LiteralPath $pendingMail -Destination $mailSettingsFile }
    if ($MailMode -eq 'Mailpit') { $mailbox = Wait-Http 'http://127.0.0.1:8025/readyz' 60 }
    else { Write-Host 'SMTP configured. Real delivery must be tested with registration or password recovery.' }

    Write-Host '[5/5] Starting Erelia Account Server...'
    Write-Host 'Identity provider: http://127.0.0.1:8081'
    if ($MailMode -eq 'Mailpit') { Write-Host 'Verification emails: http://127.0.0.1:8025' }
    Write-Host 'Gateway health: http://127.0.0.1:8080/healthz'
    Write-Host 'Keep this terminal open. Ctrl+C stops the gateway; Docker services retain their data.'
    $gateway = Start-Process -FilePath $exe -WorkingDirectory $root -ArgumentList ('--config="' + $configFile + '"') -NoNewWindow -PassThru
    try {
        $health = Wait-Http 'http://127.0.0.1:8080/healthz' 30
        if ($health.status -ne 'ok' -or $gateway.HasExited) { throw 'Gateway health check failed.' }
        Write-Host 'Local authentication stack is ready.' -ForegroundColor Green
        $gateway.WaitForExit()
        if ($gateway.ExitCode -ne 0) { throw "Gateway exited with code $($gateway.ExitCode)." }
    } finally {
        if (-not $gateway.HasExited) {
            Stop-Process -Id $gateway.Id -ErrorAction SilentlyContinue
        }
        $gateway.Dispose()
    }
} catch {
    Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
} finally {
    # Never persist plaintext credentials in Windows user/system environment.
    foreach ($name in $managedVariables) {
        [Environment]::SetEnvironmentVariable($name, $previousEnvironment[$name], 'Process')
    }
}
