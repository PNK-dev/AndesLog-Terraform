#requires -Version 5.1
<# Reactiva una pausa conservadora sin recrear ALB, ACM, DNS, archivos ni routers. #>
param([string]$NotificationEmail = '', [switch]$PlanOnly)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'entrypoint-settings.ps1')
. (Join-Path $PSScriptRoot 'conservative-runtime.ps1')
$root = Split-Path -Parent $PSScriptRoot
$awsRoot = Join-Path $root 'environments\lab\aws'
$overlayPath = Join-Path $awsRoot '99-runtime.auto.tfvars.json'
Restore-AndeslogConservativeOverlay $awsRoot $overlayPath
$overlay = @{}
$data = Get-Content -LiteralPath $overlayPath -Raw | ConvertFrom-Json -ErrorAction Stop
foreach ($property in $data.PSObject.Properties) { $overlay[$property.Name] = $property.Value }
foreach ($key in @('external_erp_certificate_domain', 'external_erp_https_enabled', 'erp_image_tag', 'enable_tailscale_router')) {
    if (-not $overlay.ContainsKey($key)) { throw "Falta $key en la configuración local; no se modificaron recursos." }
}
if ($overlay['external_erp_https_enabled'] -ne $true -or $overlay['enable_tailscale_router'] -ne $true) {
    throw 'La configuración no coincide con el laboratorio conservado; no se modificaron recursos.'
}
Select-AndeslogAwsSession
$settingsPath = Join-Path $root '.lab-runtime\operator-settings.json'
$email = Resolve-AndeslogNotificationEmail $NotificationEmail $env:TF_VAR_notification_email $settingsPath { throw 'Falta el correo de notificaciones; indícalo con -NotificationEmail.' }
$env:TF_VAR_notification_email = $email
if (-not $env:TF_CLOUD_ORGANIZATION) { $env:TF_CLOUD_ORGANIZATION = 'AndesLog' }
$account = (& aws sts get-caller-identity --query Account --output text --no-cli-pager | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $account -cne '740512966122') { throw 'La sesión AWS no corresponde a la cuenta del laboratorio.' }
$subscription = (& az account show --query id -o tsv | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $subscription -cne 'fdd833d2-a0d8-4af0-a8d6-efa6d6ce5912') { throw 'La sesión Azure no corresponde a la suscripción del laboratorio.' }
$dbId = (& terraform "-chdir=$awsRoot" output -raw db_instance_identifier | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $dbId -cne 'andeslog-lab-postgres') { throw 'No se pudo confirmar la base de datos conservada en el estado.' }
$routerId = (& terraform "-chdir=$awsRoot" output -raw tailscale_staging_router_id | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $routerId -notmatch '^i-[0-9a-f]{8,17}$') { throw 'No se pudo confirmar el router AWS conservado en el estado.' }
$routerJson = & terraform "-chdir=$awsRoot" output -json tailscale_router_ids 2>$null
if ($LASTEXITCODE -eq 0) { $routerIds = ($routerJson | Out-String) | ConvertFrom-Json; $routerIds = @($routerIds) } else { $routerIds = @($routerId) }
if ($routerIds.Count -lt 1 -or $routerIds.Count -gt 2 -or $routerId -notin $routerIds -or @($routerIds | Where-Object { $_ -notmatch '^i-[0-9a-f]{8,17}$' }).Count -gt 0) { throw 'Inventario de routers AWS inesperado.' }
$azureVmJson = & az vm list -g andeslog-lab-rg --query '[].name' -o json
if ($LASTEXITCODE -ne 0) { throw 'No se pudo consultar el inventario de routers Azure.' }
$azureVmNames = ($azureVmJson | Out-String) | ConvertFrom-Json
$azureRouters = @($azureVmNames | Where-Object { $_ -match '^andeslog-lab-tailscale-az-[abc]$' })
if ('andeslog-lab-tailscale-az-a' -notin $azureRouters) { throw 'No se encontró el router Azure conservado.' }
$haActive = $overlay.ContainsKey('activate_tailscale_ha_routes') -and $overlay['activate_tailscale_ha_routes'] -eq $true
$backupMonitor = $overlay.ContainsKey('enable_rds_backup_replication') -and $overlay['enable_rds_backup_replication'] -eq $true

# Check the complete plan before any change; reactivation must not replace or
# remove resources, alter security controls, or change the DNS/ALB.
$tfArgs = @("-chdir=$awsRoot", 'plan', '-json', '-input=false', '-lock-timeout=5m', '-detailed-exitcode',
    '-var=enable_temporary_nat=true', '-var=web_min_size=2', '-var=web_desired_capacity=2')
if ($haActive) { $tfArgs += '-var=tailscale_ha_controller_enabled=true' }
if ($backupMonitor) { $tfArgs += '-var=rds_backup_monitor_enabled=true' }
$planLines = @(& terraform @tfArgs)
$code = $LASTEXITCODE
if ($code -notin @(0, 2)) { throw 'Falló el plan Terraform; no se inició la reactivación.' }
$allowed = @('aws_eip.temporary_nat[', 'aws_nat_gateway.temporary[', 'aws_route.temporary_nat_egress[', 'aws_route.tailscale_ha_nat[', 'aws_autoscaling_group.web')
if ($haActive) { $allowed += @('aws_cloudwatch_event_rule.tailscale_ha[0]', 'aws_cloudwatch_metric_alarm.tailscale_ha_degraded[0]', 'aws_cloudwatch_metric_alarm.tailscale_ha_route_error[0]') }
if ($backupMonitor) { $allowed += @('aws_cloudwatch_event_rule.rds_backup_monitor[0]', 'aws_cloudwatch_metric_alarm.rds_backup_recovery_age[0]') }
foreach ($line in $planLines) {
    $event = $line | ConvertFrom-Json -ErrorAction Stop
    if ($event.type -ne 'planned_change') { continue }
    $address = [string]$event.change.resource.addr
    $action = [string]$event.change.action
    $recognized = @($allowed | Where-Object { $address.StartsWith($_, [StringComparison]::Ordinal) }).Count -gt 0
    if (-not $recognized -or $action -notin @('create', 'update', 'no-op')) {
        throw "El plan incluye un cambio no esperado en $address ($action); no se reactivó el laboratorio."
    }
}
Write-Host '[AndesLog] Plan comprobado: solo se admiten NAT, rutas de salida y capacidad del ERP.'
if ($PlanOnly) { return }
foreach ($vmName in $azureRouters) {
    $initialVmState = @(& az vm get-instance-view -g andeslog-lab-rg -n $vmName --query 'instanceView.statuses[].code' -o tsv)
    if ($LASTEXITCODE -ne 0 -or $initialVmState -contains 'ProvisioningState/updating') {
        throw "El router Azure $vmName todavía tiene una operación pendiente; espera antes de reactivar."
    }
}
$db = (& aws rds describe-db-instances --region us-east-1 --db-instance-identifier $dbId --query 'DBInstances[0].DBInstanceStatus' --output text | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $db -notin @('stopped', 'starting', 'available')) { throw "Estado RDS no apto para reanudar: $db." }
if ($db -eq 'stopped') {
    & aws rds start-db-instance --region us-east-1 --db-instance-identifier $dbId --query 'DBInstance.DBInstanceIdentifier' --output text | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo iniciar RDS.' }
}
if ($db -ne 'available') {
    Write-Host '[AndesLog] Esperando a que RDS esté disponible; puede tardar varios minutos.'
    & aws rds wait db-instance-available --region us-east-1 --db-instance-identifier $dbId
    if ($LASTEXITCODE -ne 0) { throw 'RDS no llegó a estar disponible; revisa su estado antes de reintentar.' }
}
$erpFunctionName = Get-AndeslogErpIngestFunctionName -ResourceGroupName 'andeslog-lab-rg'
if ($erpFunctionName) {
    & az functionapp start -g andeslog-lab-rg -n $erpFunctionName -o none
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo iniciar la Function de integración.' }
} else {
    Write-Host '[AndesLog] No hay Function de ingesta desplegada; se omite su inicio.'
}

Write-Host '[AndesLog] Restaurando los NAT y los dos nodos ERP mediante Terraform.'
$applyArgs = @("-chdir=$awsRoot", 'apply', '-input=false', '-auto-approve', '-no-color', '-lock-timeout=5m', '-var=enable_temporary_nat=true', '-var=web_min_size=2', '-var=web_desired_capacity=2')
if ($haActive) { $applyArgs += '-var=tailscale_ha_controller_enabled=false' }
if ($backupMonitor) { $applyArgs += '-var=rds_backup_monitor_enabled=false' }
& terraform @applyArgs
if ($LASTEXITCODE -ne 0) { throw 'Falló la reactivación AWS; revisa el estado y reintenta.' }
$overlay['enable_temporary_nat'] = $true
$overlay['web_min_size'] = 2
$overlay['web_desired_capacity'] = 2
[IO.File]::WriteAllText($overlayPath, ($overlay | ConvertTo-Json -Depth 30), (New-Object Text.UTF8Encoding $false))

foreach ($id in $routerIds) {
    $router = (& aws ec2 describe-instances --region us-east-1 --instance-ids $id --query 'Reservations[0].Instances[0].State.Name' --output text | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) { throw "No se pudo consultar el router AWS $id." }
    if ($router -eq 'stopped') {
        & aws ec2 start-instances --region us-east-1 --instance-ids $id --query 'StartingInstances[0].CurrentState.Name' --output text | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "No se pudo iniciar el router AWS $id." }
    }
}
foreach ($vmName in $azureRouters) {
    $vmState = @(& az vm get-instance-view -g andeslog-lab-rg -n $vmName --query 'instanceView.statuses[].code' -o tsv)
    if ($LASTEXITCODE -ne 0) { throw "No se pudo consultar el router Azure $vmName." }
    if ($vmState -contains 'PowerState/deallocated' -or $vmState -contains 'PowerState/stopped') {
        & az vm start -g andeslog-lab-rg -n $vmName --no-wait --only-show-errors
        if ($LASTEXITCODE -ne 0) { throw "Azure no aceptó el inicio de $vmName." }
    }
}
if ($haActive) {
    Write-Host '[AndesLog] Esperando a los routers Tailscale antes de reactivar el controlador.'
    $ready = $false
    for ($attempt = 0; $attempt -lt 18; $attempt++) {
        & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'test-tailscale-ha.ps1') -RouterIds ($routerIds -join ',') -FilesIp ([string]$overlay['tailscale_files_private_ip'])
        if ($LASTEXITCODE -eq 0) { $ready = $true; break }
        Start-Sleep -Seconds 10
    }
    if (-not $ready) { throw 'Los routers no confirmaron SMB; el controlador permanece pausado para evitar conmutaciones incorrectas.' }
    & terraform "-chdir=$awsRoot" apply -input=false -auto-approve -no-color '-target=aws_cloudwatch_event_rule.tailscale_ha' '-target=aws_cloudwatch_metric_alarm.tailscale_ha_degraded' '-target=aws_cloudwatch_metric_alarm.tailscale_ha_route_error' '-var=tailscale_ha_controller_enabled=true'
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo reactivar el controlador HA.' }
    $overlay['tailscale_ha_controller_enabled'] = $true
    [IO.File]::WriteAllText($overlayPath, ($overlay | ConvertTo-Json -Depth 30), (New-Object Text.UTF8Encoding $false))
}
if ($backupMonitor) {
    & terraform "-chdir=$awsRoot" apply -input=false -auto-approve -no-color '-target=aws_cloudwatch_event_rule.rds_backup_monitor' '-target=aws_cloudwatch_metric_alarm.rds_backup_recovery_age' '-var=rds_backup_monitor_enabled=true'
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo reactivar el monitor de respaldo regional.' }
    $overlay['rds_backup_monitor_enabled'] = $true
    [IO.File]::WriteAllText($overlayPath, ($overlay | ConvertTo-Json -Depth 30), (New-Object Text.UTF8Encoding $false))
}
Write-Host '[AndesLog] Esperando dos destinos saludables del ERP.'
$target = (& terraform "-chdir=$awsRoot" output -raw web_target_group_arn | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or -not $target) { throw 'No se pudo obtener el Target Group.' }
$healthy = $false
for ($i = 0; $i -lt 90; $i++) {
    $count = (& aws elbv2 describe-target-health --region us-east-1 --target-group-arn $target --query "length(TargetHealthDescriptions[?TargetHealth.State=='healthy'])" --output text | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo consultar la salud del balanceador.' }
    if ([int]$count -ge 2) { $healthy = $true; break }
    Start-Sleep -Seconds 10
}
if (-not $healthy) { throw 'Los dos nodos no alcanzaron estado saludable; revisa el ASG y vuelve a consultar.' }
$url = 'https://' + [string]$overlay['external_erp_certificate_domain']
$response = Invoke-RestMethod -Uri "$url/api/health/ready" -TimeoutSec 15
if ($response.status -ne 'ready' -or $response.database -ne 'ok') { throw 'El ERP no confirmó disponibilidad de la base por HTTPS.' }
Write-Host "[AndesLog] ERP disponible: $url"
Write-Host '[AndesLog] La conectividad Tailscale debe comprobarse por separado; una identidad que nunca fue autorizada puede requerir aprobación inicial.'
