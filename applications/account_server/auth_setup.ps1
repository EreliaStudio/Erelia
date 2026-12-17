# Shared local-auth setup functions. No side effects when dot-sourced.
function New-SmtpSettings {
    param([Parameter(Mandatory)][string]$Mode,
          [string]$ServerName, [int]$Port, [string]$TlsMode,
          [string]$Sender, [string]$Username, [string]$Password)
    if ($Mode -eq 'Mailpit') {
        return @{ host='mailpit'; port='1025'; from='accounts@erelia.test';
            fromDisplayName='Erelia Local'; auth='false'; ssl='false'; starttls='false' }
    }
    if ($Mode -ne 'Smtp' -or [Uri]::CheckHostName($ServerName) -ne [UriHostNameType]::Dns -or
        $ServerName -notmatch '\.' -or $Port -lt 1 -or $Port -gt 65535 -or
        $TlsMode -notin @('StartTls','ImplicitTls') -or
        [string]::IsNullOrWhiteSpace($Username) -or [string]::IsNullOrWhiteSpace($Password)) {
        throw 'SMTP requires a DNS hostname, valid port, TLS mode and nonempty credentials.'
    }
    try { $address = New-Object System.Net.Mail.MailAddress($Sender) }
    catch { throw 'Enter a valid sender email address.' }
    if ($address.Address -cne $Sender) { throw 'Enter a sender address without a display name.' }
    return @{ host=$ServerName; port=[string]$Port; from=$Sender; fromDisplayName='Erelia';
        auth='true'; user=$Username; password=$Password;
        ssl=([string]($TlsMode -eq 'ImplicitTls')).ToLowerInvariant();
        starttls=([string]($TlsMode -eq 'StartTls')).ToLowerInvariant() }
}

function Set-EreliaBasicScope {
    param([string]$RealmUrl, [hashtable]$Headers)
    $clients = @((Invoke-RestMethod -Uri "$RealmUrl/clients?clientId=erelia-client" -Headers $Headers -TimeoutSec 15) |
        Where-Object { $_.clientId -ceq 'erelia-client' })
    $scopes = @((Invoke-RestMethod -Uri "$RealmUrl/client-scopes" -Headers $Headers -TimeoutSec 15) |
        Where-Object { $_.name -ceq 'basic' -and $_.protocol -eq 'openid-connect' })
    if ($clients.Count -ne 1 -or $scopes.Count -ne 1) {
        throw 'Required Keycloak client or basic scope is missing; inspect the realm without resetting it.'
    }
    $client = $clients[0]
    $scope = $scopes[0]
    $mapper = @((Invoke-RestMethod -Uri "$RealmUrl/client-scopes/$($scope.id)/protocol-mappers/models" -Headers $Headers -TimeoutSec 15) |
        Where-Object { $_.protocolMapper -eq 'oidc-sub-mapper' -and $_.config.'access.token.claim' -eq 'true' -and $_.config.'introspection.token.claim' -eq 'true' })
    if ($mapper.Count -eq 0) { throw 'The basic scope lacks its required subject mapper; repair it in Keycloak administration.' }
    $offline = @((Invoke-RestMethod -Uri "$RealmUrl/client-scopes" -Headers $Headers -TimeoutSec 15) |
        Where-Object { $_.name -ceq 'offline_access' -and $_.protocol -eq 'openid-connect' })
    if ($offline.Count -ne 1) { throw 'Required offline_access scope is missing.' }
    $optional = "$RealmUrl/clients/$($client.id)/optional-client-scopes"
    $assignedOptional = @((Invoke-RestMethod -Uri $optional -Headers $Headers -TimeoutSec 15))
    if ($offline[0].id -notin @($assignedOptional | ForEach-Object { $_.id })) {
        Invoke-RestMethod -Method Put -Uri "$optional/$($offline[0].id)" -Headers $Headers -TimeoutSec 15 | Out-Null
    }
    $uri = "$RealmUrl/clients/$($client.id)/default-client-scopes"
    $assigned = @((Invoke-RestMethod -Uri $uri -Headers $Headers -TimeoutSec 15))
    if ($scope.id -notin @($assigned | ForEach-Object { $_.id })) {
        Invoke-RestMethod -Method Put -Uri "$uri/$($scope.id)" -Headers $Headers -TimeoutSec 15 | Out-Null
        $assigned = @((Invoke-RestMethod -Uri $uri -Headers $Headers -TimeoutSec 15))
        if ($scope.id -notin @($assigned | ForEach-Object { $_.id })) { throw 'Could not assign the basic scope.' }
        Write-Host 'Migrated the existing Erelia client to the required basic scope.'
    }
}
