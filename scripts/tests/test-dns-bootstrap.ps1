#requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'dns-bootstrap.ps1')

$settings = [pscustomobject]@{
    subscription_id = '00000000-0000-0000-0000-000000000001'
    erp_hostname = 'erp.example.com'
    traffic_manager_name = 'andeslog-test'
    recovery_mode = $false
}
$resolved = Resolve-AndeslogStableDns $settings 'erp.example.com' $settings.subscription_id
if ($resolved.profile -cne 'andeslog-test') { throw 'No se recuperó el perfil.' }
foreach ($case in @('hostname', 'subscription', 'recovery')) {
    $copy = $settings | ConvertTo-Json | ConvertFrom-Json
    if ($case -eq 'hostname') { $copy.erp_hostname = 'other.example.com' }
    if ($case -eq 'subscription') { $copy.subscription_id = '00000000-0000-0000-0000-000000000002' }
    if ($case -eq 'recovery') { $copy.recovery_mode = $true }
    $failed = $false
    try { $null = Resolve-AndeslogStableDns $copy 'erp.example.com' $settings.subscription_id }
    catch { $failed = $true }
    if (-not $failed) { throw "No se rechazó la inconsistencia: $case" }
}
Write-Host 'PASS recuperación de configuración DNS y protección contra inconsistencias'

$record = [pscustomobject]@{ Type = 'CNAME'; Name = 'erp.example.com'; NameHost = 'andeslog-test.trafficmanager.net.' }
if ((Resolve-AndeslogTrafficManagerName 'erp.example.com' '' @($record)) -cne 'andeslog-test') { throw 'No se recuperó el nombre desde el CNAME.' }
foreach ($case in @('wrong-profile', 'wrong-domain', 'non-traffic-manager')) {
    $candidate = $record | ConvertTo-Json | ConvertFrom-Json
    $requested = ''
    if ($case -eq 'wrong-profile') { $requested = 'other-profile' }
    if ($case -eq 'wrong-domain') { $candidate.Name = 'other.example.com' }
    if ($case -eq 'non-traffic-manager') { $candidate.NameHost = 'elsewhere.example.com' }
    $failed = $false
    try { $null = Resolve-AndeslogTrafficManagerName 'erp.example.com' $requested @($candidate) } catch { $failed = $true }
    if (-not $failed) { throw "No se rechazó el CNAME inconsistente: $case" }
}
Write-Host 'PASS recuperación del perfil desde CNAME y rechazo de destinos inconsistentes'
