$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'tailscale-guard.ps1')
$awsRouter = 'aws_instance.tailscale_router[0]'
$azureRouter = 'azurerm_linux_virtual_machine.tailscale_router[0]'
$awsRoute = 'aws_route.tailscale_files_test[0]'
$azureRule = 'azurerm_network_security_rule.files_from_tailscale_test[0]'
$settings = @{ enable_tailscale_router = $true; enable_tailscale_files_test = $true; tailscale_files_private_ip = '10.20.11.4' }
function Reject([scriptblock]$action) {
    $rejected = $false
    try { & $action } catch { $rejected = $true }
    if (-not $rejected) { throw 'La validacion debio rechazar una configuracion insegura.' }
}
Assert-AndeslogTailscaleGuard @() @() @{} @{} $true ''
Assert-AndeslogTailscaleGuard @($awsRouter, $awsRoute) @($azureRouter, $azureRule) $settings $settings $false '10.20.11.4'
Reject { Assert-AndeslogTailscaleGuard @($awsRouter) @($azureRouter) @{} @{} $false '' }
Reject { Assert-AndeslogTailscaleGuard @($awsRouter) @($azureRouter) $settings $settings $true '' }
Reject { Assert-AndeslogTailscaleGuard @($awsRouter, $awsRoute) @($azureRouter, $azureRule) $settings $settings $false '10.20.11.5' }
Reject { Assert-AndeslogTailscaleGuard @($awsRouter, $awsRoute) @($azureRouter) $settings $settings $false '10.20.11.4' }
Assert-AndeslogTailscaleGuard @($awsRouter, $awsRoute) @($azureRouter) $settings $settings $false '10.20.11.4' $true
Assert-AndeslogTailscaleGuard @($awsRouter) @() $settings $settings $false '' $true
$haAwsRouter = 'aws_instance.tailscale_router[1]'
$haAzureRouter = 'azurerm_linux_virtual_machine.tailscale_router[1]'
$haRoute = 'aws_route_table.tailscale_ha["app-a"]'
Reject { Assert-AndeslogTailscaleGuard @($awsRouter, $haAwsRouter, $awsRoute) @($azureRouter, $haAzureRouter, $azureRule) $settings $settings $false '10.20.11.4' }
$haSettings = @{ enable_tailscale_router = $true; enable_tailscale_files_test = $true; tailscale_files_private_ip = '10.20.11.4'; enable_tailscale_ha = $true }
Reject { Assert-AndeslogTailscaleGuard @($awsRouter, $haAwsRouter, $awsRoute, $haRoute) @($azureRouter, $haAzureRouter, $azureRule) $haSettings $haSettings $false '10.20.11.4' }
Write-Output 'Tailscale guard: 10 scenarios passed.'
