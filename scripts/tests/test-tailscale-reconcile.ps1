$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'tailscale-reconcile.ps1')
$key = 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICzB9jNrEHAx42nsMry0fRYO80BbZutgE2W3DTlxZqwy mock'
$route = 'aws_route.tailscale_files_test[0]'
$rule = 'azurerm_network_security_rule.files_from_tailscale_test[0]'
function Reject([scriptblock]$action) {
    $rejected = $false
    try { & $action } catch { $rejected = $true }
    if (-not $rejected) { throw 'Se debio rechazar la configuracion insegura.' }
}
$aw = @{}; $az = @{}
Resolve-AndeslogTailscaleSettings @() @() $aw $az '' '' '' $key
if (-not $aw.enable_tailscale_router -or $aw.enable_tailscale_files_test -or $az.tailscale_router_ssh_public_key -cne $key) { throw 'Preparacion inicial incorrecta.' }
$aw = @{ enable_tailscale_ha=$true; activate_tailscale_ha_routes=$true; tailscale_ha_routers_verified=$true; enable_tailscale_files_test=$true; tailscale_files_private_ip='10.20.11.4' }
$az = @{ enable_tailscale_ha=$true; enable_tailscale_files_test=$true; tailscale_files_private_ip='10.20.11.4' }
Resolve-AndeslogTailscaleSettings @() @() $aw $az '' '' '' $key
Resolve-AndeslogTailscaleHaSettings @() @() $aw $az $null
if ($aw.activate_tailscale_ha_routes -or $aw.tailscale_ha_routers_verified -or $aw.enable_tailscale_files_test -or $az.enable_tailscale_files_test -or $aw.tailscale_files_private_ip -or $az.tailscale_files_private_ip -or $aw.enable_tailscale_ha -or $az.enable_tailscale_ha) { throw 'La recreacion sin routers conservo aprobaciones o HA antes de establecer la primera ruta.' }
$aw = @{ enable_tailscale_ha=$true }; $az = @{ enable_tailscale_ha=$true }
Resolve-AndeslogTailscaleSettings @() @('azurerm_linux_virtual_machine.tailscale_router[1]') $aw $az '' '' '' $key
if (-not $aw.enable_tailscale_ha -or -not $az.enable_tailscale_ha) { throw 'La reanudacion parcial desactivo HA aunque ya existe el segundo router.' }
$aw = @{}; $az = @{}
Resolve-AndeslogTailscaleSettings @($route) @($rule) $aw $az '10.20.11.4' '10.20.11.4/32' '10.20.11.4/32' $key
if (-not $aw.enable_tailscale_files_test -or $az.tailscale_files_private_ip -cne '10.20.11.4') { throw 'Recuperacion de clon incorrecta.' }
$aw = @{}; $az = @{}
Resolve-AndeslogTailscaleSettings @() @($rule) $aw $az '10.20.11.4' '' '10.20.11.4/32' $key
if (-not $aw.enable_tailscale_files_test) { throw 'Reanudacion parcial incorrecta.' }
Reject { Resolve-AndeslogTailscaleSettings @($route) @($rule) @{} @{} '10.20.11.4' '10.20.11.5/32' '10.20.11.4/32' $key }
Reject { Resolve-AndeslogTailscaleSettings @($route) @($rule) @{} @{} '192.168.1.1' '192.168.1.1/32' '192.168.1.1/32' $key }
Reject { Resolve-AndeslogTailscaleSettings @() @() @{} @{} '' '' '' '' }
if ((Get-AndeslogStateCidr "  destination_cidr_block = `"10.20.11.4/32`"`n" 'destination_cidr_block') -ne '10.20.11.4/32') { throw 'Lectura de estado incorrecta.' }
Reject { Get-AndeslogStateCidr 'no cidr' 'destination_cidr_block' }
$vmState = "    name = `"router-azure`"`n    resource_group_name = `"andeslog-lab-rg`"`n    os_disk {`n        name = `"disk-name`"`n    }`n"
if ((Get-AndeslogVmStateAttribute $vmState 'name') -ne 'router-azure') { throw 'Se confundio el nombre de la VM con el de un disco.' }
if ((Get-AndeslogVmStateAttribute $vmState 'resource_group_name') -ne 'andeslog-lab-rg') { throw 'No se recupero el grupo de la VM.' }
Reject { Get-AndeslogVmStateAttribute $vmState 'admin_password' }
$haAws = @('aws_instance.tailscale_router[1]', 'aws_route_table.tailscale_ha["app-a"]')
$haAzure = @('azurerm_linux_virtual_machine.tailscale_router[1]', 'azurerm_linux_virtual_machine.tailscale_router[2]')
$haState = [pscustomobject]@{ enabled = $true; routes_active = $true; controller_enabled = $true; role_arn = 'arn:aws:iam::123456789012:role/LabRole' }
$aw = @{}; $az = @{}
Resolve-AndeslogTailscaleHaSettings $haAws $haAzure $aw $az $haState
if (-not $aw.activate_tailscale_ha_routes -or -not $az.enable_tailscale_ha -or $aw.tailscale_ha_lambda_role_arn -cne $haState.role_arn) { throw 'No se recuperó la configuración HA.' }
$aw = @{}; $az = @{}
Resolve-AndeslogTailscaleSettings $haAws $haAzure $aw $az '' '' '' $key
Resolve-AndeslogTailscaleHaSettings $haAws $haAzure $aw $az $haState
if (-not $aw.activate_tailscale_ha_routes -or -not $aw.tailscale_ha_routers_verified) { throw 'La reconciliacion HA no restauro la aprobacion comprobada en el estado de la flota existente.' }
Reject { Resolve-AndeslogTailscaleHaSettings $haAws @($haAzure[0]) @{} @{} $haState }
$stageState = [pscustomobject]@{ enabled = $false; routes_active = $false; controller_enabled = $true; role_arn = '' }
Reject { Resolve-AndeslogTailscaleHaSettings @() @($haAzure[0]) @{} @{} $stageState }
$aw = @{}; $az = @{}
Resolve-AndeslogTailscaleHaSettings @() @($haAzure[0]) $aw $az $stageState $true
if (-not $aw.enable_tailscale_ha -or $aw.activate_tailscale_ha_routes) { throw 'La reanudación parcial HA no es segura.' }
Write-Output 'Tailscale reconciliation: 18 scenarios passed.'
