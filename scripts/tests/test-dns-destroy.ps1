$ErrorActionPreference = 'Stop'
$scriptsRoot = Split-Path -Parent $PSScriptRoot
$savedOrganization = $env:TF_CLOUD_ORGANIZATION
$global:dnsDestroyMode = 'safe'
$global:applyCount = 0
function global:az { $global:LASTEXITCODE = 0; return '00000000-0000-0000-0000-000000000001' }
function global:terraform {
    $global:LASTEXITCODE = 0
    if ($args -contains 'init') { return 'initialized' }
    if ($args -contains 'output') {
        return '{"edge_settings":{"value":{"subscription_id":"00000000-0000-0000-0000-000000000001","resource_group_name":"andeslog-edge-rg","resource_group_location":"westus2","traffic_manager_name":"andeslog-test","erp_hostname":"erp.example.com","primary_alb_hostname":"andeslog-123.us-east-1.elb.amazonaws.com","recovery_alb_hostname":"","recovery_mode":false}}}'
    }
    if ($args -contains 'plan') {
        $out = @($args | Where-Object { $_ -like '-out=*' })
        [IO.File]::WriteAllText($out[0].Substring(5), 'test-plan')
        return 'mock plan'
    }
    if ($args -contains 'show') {
        $address = if ($global:dnsDestroyMode -eq 'safe') { 'azurerm_traffic_manager_profile.erp' } else { 'azurerm_storage_account.unexpected' }
        return (@{ resource_changes = @(@{ mode = 'managed'; address = $address; change = @{ actions = @('delete') } }) } | ConvertTo-Json -Depth 8 -Compress)
    }
    if ($args -contains 'apply') { $global:applyCount++; return 'mock apply' }
    throw 'Comando Terraform inesperado.'
}
try {
    & (Join-Path $scriptsRoot 'detener-dns.ps1')
    if ($global:applyCount -ne 1) { throw 'No se aplicó el plan permitido.' }
    $global:dnsDestroyMode = 'unexpected'
    $blocked = $false
    try { & (Join-Path $scriptsRoot 'detener-dns.ps1') } catch { $blocked = $true }
    if (-not $blocked -or $global:applyCount -ne 1) { throw 'El plan con recursos inesperados no debe ejecutarse.' }
    Write-Output 'DNS destroy: allowed profile and rejected unexpected resources passed.'
} finally {
    $env:TF_CLOUD_ORGANIZATION = $savedOrganization
    Remove-Item function:az, function:terraform -ErrorAction SilentlyContinue
}
