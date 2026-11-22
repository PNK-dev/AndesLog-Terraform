$ErrorActionPreference = 'Stop'
$source = Split-Path -Parent $PSScriptRoot
$root = Join-Path ([IO.Path]::GetTempPath()) ('andeslog-dns-entrypoint-' + [guid]::NewGuid().ToString('N'))
$savedProfile = $env:AWS_PROFILE
$savedRegion = $env:AWS_REGION
$savedDefaultRegion = $env:AWS_DEFAULT_REGION
$savedOrganization = $env:TF_CLOUD_ORGANIZATION
$savedEmail = $env:TF_VAR_notification_email
$savedTrafficManager = $env:ANDESLOG_TRAFFIC_MANAGER_NAME
$global:deployArguments = @()
$global:dnsAvailability = 'true'

function global:aws { $global:LASTEXITCODE = 0; return '740512966122' }
function global:terraform {
    $global:LASTEXITCODE = 0
    if ($args -contains 'output') { return '{}' }
    if ($args -contains 'init') { return 'initialized' }
    throw 'Terraform no esperado en la prueba.'
}
function global:az {
    $global:LASTEXITCODE = 0
    if ($args -contains 'check-dns') { return $global:dnsAvailability }
    throw 'Consulta Azure no esperada en la prueba.'
}
function global:Resolve-DnsName {
    param($Name, $Type)
    return [pscustomobject]@{ Type = 'CNAME'; Name = $Name; NameHost = 'andeslog-test.trafficmanager.net.' }
}
function global:powershell { $global:LASTEXITCODE = 0; $global:deployArguments = @($args) }

try {
    New-Item -ItemType Directory -Path (Join-Path $root 'scripts'), (Join-Path $root 'environments\lab\aws'), (Join-Path $root 'environments\edge\azure') -Force | Out-Null
    foreach ($file in @('iniciar.ps1', 'entrypoint-settings.ps1', 'dns-bootstrap.ps1')) {
        Copy-Item -LiteralPath (Join-Path $source $file) -Destination (Join-Path $root 'scripts')
    }
    $script = Join-Path $root 'scripts\iniciar.ps1'
    & $script -NotificationEmail 'operator@example.org' -ErpDnsName 'erp.example.com' -ExternalDns -AdoptRetainedAzureData -RdsSnapshot 'andeslog-test'
    $overlay = Get-Content -LiteralPath (Join-Path $root 'environments\lab\aws\99-runtime.auto.tfvars.json') -Raw | ConvertFrom-Json
    if (-not $overlay.enable_traffic_manager_probe -or $overlay.traffic_manager_probe_hostname -cne 'erp.example.com') { throw 'No se habilitó la sonda DNS.' }
    if ($env:ANDESLOG_TRAFFIC_MANAGER_NAME -cne 'andeslog-test') { throw 'No se recuperó el perfil DNS desde el CNAME.' }
    $argsText = $global:deployArguments -join ' '
    if ($argsText -notmatch '-AdoptRetainedAzureData' -or $argsText -notmatch '-RdsSnapshot andeslog-test') { throw 'No se transmitieron las opciones de datos conservados.' }

    $global:deployArguments = @()
    $global:dnsAvailability = 'false'
    $failed = $false
    try { & $script -NotificationEmail 'operator@example.org' -ErpDnsName 'erp.example.com' -ExternalDns } catch { $failed = $true }
    if (-not $failed -or $global:deployArguments.Count -ne 0) { throw 'Un nombre DNS no disponible debe impedir el despliegue.' }
    Write-Output 'External DNS entrypoint: existing CNAME, retained data and unavailable name passed.'
} finally {
    $env:AWS_PROFILE = $savedProfile
    $env:AWS_REGION = $savedRegion
    $env:AWS_DEFAULT_REGION = $savedDefaultRegion
    $env:TF_CLOUD_ORGANIZATION = $savedOrganization
    $env:TF_VAR_notification_email = $savedEmail
    $env:ANDESLOG_TRAFFIC_MANAGER_NAME = $savedTrafficManager
    Remove-Item function:aws, function:terraform, function:az, function:Resolve-DnsName, function:powershell -ErrorAction SilentlyContinue
    # Delete only the random test directory created above, after checking its parent and prefix.
    $resolved = [IO.Path]::GetFullPath($root)
    $tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') + '\'
    if ($resolved.StartsWith($tempRoot, [StringComparison]::OrdinalIgnoreCase) -and (Split-Path $resolved -Leaf) -like 'andeslog-dns-entrypoint-*' -and (Test-Path -LiteralPath $resolved)) {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
