$ErrorActionPreference = 'Stop'
$scriptsRoot = Split-Path -Parent $PSScriptRoot
$savedOrganization = $env:TF_CLOUD_ORGANIZATION
$global:appliedPlan = $false
function global:az { $global:LASTEXITCODE = 0; return '00000000-0000-0000-0000-000000000001' }
function global:terraform {
    $global:LASTEXITCODE = 0
    if ($args -contains 'init') { return 'initialized' }
    if ($args -contains 'output' -and $args -contains 'alb_dns_name') { return 'andeslog-123.us-east-1.elb.amazonaws.com' }
    if ($args -contains 'output' -and $args -contains '-json') { return '{}' }
    if ($args -contains 'plan') {
        $out = @($args | Where-Object { $_ -like '-out=*' })
        if ($out.Count -ne 1) { throw 'Falta el plan de prueba.' }
        [IO.File]::WriteAllText($out[0].Substring(5), 'test-plan')
        return 'mock plan'
    }
    if ($args -contains 'show') {
        return '{"resource_changes":[{"address":"azurerm_resource_group.edge","change":{"actions":["create"]}},{"address":"azurerm_traffic_manager_profile.erp","change":{"actions":["create"]}},{"address":"azurerm_traffic_manager_external_endpoint.primary","change":{"actions":["create"]}}]}'
    }
    if ($args -contains 'apply') { $global:appliedPlan = $true; return 'mock apply' }
    throw 'Comando Terraform inesperado en la prueba.'
}
try {
    & (Join-Path $scriptsRoot 'sincronizar-dns.ps1') -TrafficManagerName 'andeslog-test' -ErpHostname 'erp.example.com' -PlanOnly
    if ($global:appliedPlan) { throw 'PlanOnly no debe aplicar.' }
    & (Join-Path $scriptsRoot 'sincronizar-dns.ps1') -TrafficManagerName 'andeslog-test' -ErpHostname 'erp.example.com'
    if (-not $global:appliedPlan) { throw 'La recreación del perfil no delegó el plan aprobado.' }
    Write-Output 'DNS recreation: empty state, reviewed creation and plan-only passed.'
} finally {
    $env:TF_CLOUD_ORGANIZATION = $savedOrganization
    Remove-Item function:az, function:terraform -ErrorAction SilentlyContinue
}
