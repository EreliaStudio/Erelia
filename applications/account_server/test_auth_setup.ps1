[CmdletBinding()]
param([switch]$Live)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'auth_setup.ps1')
function Assert([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}
$local = New-SmtpSettings -Mode Mailpit
Assert ($local.host -eq 'mailpit' -and $local.auth -eq 'false') 'Local mail configuration changed.'
$parameters = @{ Mode='Smtp'; ServerName='smtp-relay.brevo.com'; Port=587; TlsMode='StartTls';
    Sender='accounts@example.test'; Username='test-user'; Password='test-fixture' }
$smtp = New-SmtpSettings @parameters
Assert ($smtp.starttls -eq 'true' -and $smtp.ssl -eq 'false' -and $smtp.auth -eq 'true') 'STARTTLS configuration invalid.'
$parameters.TlsMode = 'ImplicitTls'; $parameters.Port = 465
$smtp = New-SmtpSettings @parameters
Assert ($smtp.starttls -eq 'false' -and $smtp.ssl -eq 'true') 'Implicit TLS configuration invalid.'
foreach ($case in @(@{Key='TlsMode';Value='None'}, @{Key='Port';Value=0}, @{Key='Password';Value=''},
        @{Key='ServerName';Value='http://invalid.test'}, @{Key='Sender';Value='bad address'}, @{Key='Username';Value=' ' })) {
    $old = $parameters[$case.Key]
    $parameters[$case.Key] = $case.Value
    $failed = $false
    try { New-SmtpSettings @parameters | Out-Null } catch { $failed = $true }
    Assert $failed "Invalid SMTP setting accepted: $($case.Key)"
    $parameters[$case.Key] = $old
}
if ($Live) {
    $base = 'http://127.0.0.1:8081'
    $token = Invoke-RestMethod -Method Post -Uri "$base/realms/master/protocol/openid-connect/token" -ContentType 'application/x-www-form-urlencoded' -Body @{
        client_id='admin-cli'; grant_type='password'; username=$env:KEYCLOAK_ADMIN_USERNAME; password=$env:KEYCLOAK_ADMIN_PASSWORD
    } -TimeoutSec 15
    $headers=@{Authorization="Bearer $($token.access_token)"}
    $url="$base/admin/realms/erelia"
    Set-EreliaBasicScope -RealmUrl $url -Headers $headers
    Set-EreliaBasicScope -RealmUrl $url -Headers $headers
    Invoke-RestMethod -Method Put -Uri $url -Headers $headers -ContentType 'application/json' -Body (@{smtpServer=$local} | ConvertTo-Json -Depth 4) -TimeoutSec 15 | Out-Null
    $realm = Invoke-RestMethod -Uri $url -Headers $headers -TimeoutSec 15
    Assert ($realm.verifyEmail -and $realm.smtpServer.host -eq 'mailpit') 'Live realm configuration failed.'
}
Write-Host 'AUTH_SETUP_TEST_PASSED'
