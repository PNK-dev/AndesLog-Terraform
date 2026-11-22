#requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'dns-plan-guard.ps1')

function Test-Plan([string]$json, [bool]$allowed, [string]$name) {
    $threw = $false
    try { Assert-AndeslogDnsPlan ($json | ConvertFrom-Json) }
    catch { $threw = $true }
    if ($threw -eq $allowed) { throw "Resultado inesperado: $name" }
    Write-Host "PASS $name"
}

Test-Plan '{"resource_changes":[{"address":"azurerm_resource_group.edge","change":{"actions":["create"]}},{"address":"azurerm_traffic_manager_profile.erp","change":{"actions":["create"]}},{"address":"azurerm_traffic_manager_external_endpoint.primary","change":{"actions":["create"]}}]}' $true 'creación inicial'
Test-Plan '{"resource_changes":[{"address":"azurerm_traffic_manager_external_endpoint.primary","change":{"actions":["update"],"before":{"target":"old","enabled":true,"priority":1},"after":{"target":"new","enabled":true,"priority":1}}}]}' $true 'actualización del ALB'
Test-Plan '{"resource_changes":[{"address":"azurerm_traffic_manager_external_endpoint.primary","change":{"actions":["update"],"before":{"target":"old","enabled":true},"after":{"target":"new","enabled":false}}}]}' $false 'no habilita un cambio de modo'
Test-Plan '{"resource_changes":[{"address":"azurerm_traffic_manager_profile.erp","change":{"actions":["delete","create"]}}]}' $false 'no reemplaza el perfil'
Test-Plan '{"resource_changes":[{"address":"azurerm_traffic_manager_external_endpoint.recovery[0]","change":{"actions":["create"]}}]}' $false 'no crea recuperación sin revisión'
