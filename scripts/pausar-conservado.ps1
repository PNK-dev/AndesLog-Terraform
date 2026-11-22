#requires -Version 5.1
<# Pausa el laboratorio conservando ALB, ACM, DNS, Tailscale y datos. #>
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
if ($LASTEXITCODE -ne 0 -or $dbId -cne 'andeslog-lab-postgres') { throw 'No se pudo confirmar la base conservada en el estado.' }
$routerId = (& terraform "-chdir=$awsRoot" output -raw tailscale_staging_router_id | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $routerId -notmatch '^i-[0-9a-f]{8,17}$') { throw 'No se pudo confirmar el router AWS en el estado.' }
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
$asg = (& terraform "-chdir=$awsRoot" output -raw web_auto_scaling_group_name | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $asg -cne 'andeslog-lab-web-asg') { throw 'No se pudo confirmar el grupo ERP en el estado.' }

# Reject any changes beyond scaling the ERP to zero and removing temporary NAT.
$tfArgs = @("-chdir=$awsRoot", 'plan', '-json', '-input=false', '-lock-timeout=5m', '-detailed-exitcode',
    '-var=enable_temporary_nat=false', '-var=web_min_size=0', '-var=web_desired_capacity=0')
if ($haActive) { $tfArgs += '-var=tailscale_ha_controller_enabled=false' }
if ($backupMonitor) { $tfArgs += '-var=rds_backup_monitor_enabled=false' }
$planLines = @(& terraform @tfArgs)
if ($LASTEXITCODE -notin @(0, 2)) { throw 'Falló el plan Terraform; no se inició la pausa.' }
foreach ($line in $planLines) {
    $event = $line | ConvertFrom-Json -ErrorAction Stop
    if ($event.type -ne 'planned_change') { continue }
    $address = [string]$event.change.resource.addr
    $action = [string]$event.change.action
    $nat = $address.StartsWith('aws_eip.temporary_nat[', [StringComparison]::Ordinal) -or
           $address.StartsWith('aws_nat_gateway.temporary[', [StringComparison]::Ordinal) -or
           $address.StartsWith('aws_route.temporary_nat_egress[', [StringComparison]::Ordinal) -or
           $address.StartsWith('aws_route.tailscale_ha_nat[', [StringComparison]::Ordinal)
    $haControl = $haActive -and $address -in @('aws_cloudwatch_event_rule.tailscale_ha[0]', 'aws_cloudwatch_metric_alarm.tailscale_ha_degraded[0]', 'aws_cloudwatch_metric_alarm.tailscale_ha_route_error[0]')
    $backupControl = $backupMonitor -and $address -in @('aws_cloudwatch_event_rule.rds_backup_monitor[0]', 'aws_cloudwatch_metric_alarm.rds_backup_recovery_age[0]')
    if (-not (($nat -and $action -eq 'delete') -or ($address -ceq 'aws_autoscaling_group.web' -and $action -eq 'update') -or ($haControl -and $action -eq 'update') -or ($backupControl -and $action -eq 'update'))) {
        throw "El plan incluye un cambio no esperado en $address ($action); no se inició la pausa."
    }
}
Write-Host '[AndesLog] Plan comprobado: se conserva el ALB, ACM, los datos y las identidades de routers.'
if ($PlanOnly) { return }

if ($haActive) {
    & aws events disable-rule --region us-east-1 --name andeslog-lab-tailscale-ha
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo pausar el controlador Tailscale.' }
    & aws cloudwatch disable-alarm-actions --region us-east-1 --alarm-names andeslog-lab-tailscale-ha-degraded andeslog-lab-tailscale-ha-route-error
    if ($LASTEXITCODE -ne 0) { throw 'No se pudieron pausar las notificaciones HA.' }
    $overlay['tailscale_ha_controller_enabled'] = $false
    [IO.File]::WriteAllText($overlayPath, ($overlay | ConvertTo-Json -Depth 30), (New-Object Text.UTF8Encoding $false))
}
if ($backupMonitor) {
    & aws events disable-rule --region us-east-1 --name andeslog-lab-rds-backup-monitor
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo pausar el monitor de respaldo regional.' }
    & aws cloudwatch disable-alarm-actions --region us-east-1 --alarm-names andeslog-lab-rds-regional-recovery-age
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo pausar la alarma de respaldo regional.' }
    $overlay['rds_backup_monitor_enabled'] = $false
    [IO.File]::WriteAllText($overlayPath, ($overlay | ConvertTo-Json -Depth 30), (New-Object Text.UTF8Encoding $false))
}
& aws autoscaling update-auto-scaling-group --region us-east-1 --auto-scaling-group-name $asg --min-size 0 --desired-capacity 0
if ($LASTEXITCODE -ne 0) { throw 'No se pudo detener la flota ERP.' }
$overlay['web_min_size'] = 0; $overlay['web_desired_capacity'] = 0
[IO.File]::WriteAllText($overlayPath, ($overlay | ConvertTo-Json -Depth 30), (New-Object Text.UTF8Encoding $false))
foreach ($id in $routerIds) {
    $router = (& aws ec2 describe-instances --region us-east-1 --instance-ids $id --query 'Reservations[0].Instances[0].State.Name' --output text | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) { throw "No se pudo consultar el router AWS $id." }
    if ($router -eq 'running') {
        & aws ec2 stop-instances --region us-east-1 --instance-ids $id --query 'StoppingInstances[0].CurrentState.Name' --output text | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "No se pudo detener el router AWS $id." }
    } elseif ($router -notin @('stopped', 'stopping')) { throw "Estado inesperado del router AWS $id`: $router." }
}
$erpFunctionName = Get-AndeslogErpIngestFunctionName -ResourceGroupName 'andeslog-lab-rg'
if ($erpFunctionName) {
    & az functionapp stop -g andeslog-lab-rg -n $erpFunctionName -o none
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo detener la Function de integración.' }
} else {
    Write-Host '[AndesLog] No hay Function de ingesta desplegada; se omite su detención.'
}
foreach ($vmName in $azureRouters) {
    $vmState = @(& az vm get-instance-view -g andeslog-lab-rg -n $vmName --query 'instanceView.statuses[].code' -o tsv)
    if ($LASTEXITCODE -ne 0) { throw "No se pudo consultar el router Azure $vmName." }
    if ($vmState -notcontains 'PowerState/deallocated') {
        & az vm deallocate -g andeslog-lab-rg -n $vmName --no-wait --only-show-errors
        if ($LASTEXITCODE -ne 0) { Write-Warning "Azure no aceptó la desasignación de $vmName; comprueba su estado." }
        else { Write-Host "[AndesLog] Desasignación solicitada para $vmName." }
    }
}
Write-Host '[AndesLog] Esperando el drenaje del balanceador y la salida de las EC2.'
$empty = $false
for ($i = 0; $i -lt 60; $i++) {
    $count = (& aws autoscaling describe-auto-scaling-groups --region us-east-1 --auto-scaling-group-names $asg --query 'length(AutoScalingGroups[0].Instances)' --output text | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo comprobar la flota ERP.' }
    if ($count -eq '0') { $empty = $true; break }
    Start-Sleep -Seconds 10
}
if (-not $empty) { throw 'El ASG no terminó de vaciarse; revisa su estado antes de reintentar.' }
$db = (& aws rds describe-db-instances --region us-east-1 --db-instance-identifier $dbId --query 'DBInstances[0].DBInstanceStatus' --output text | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $db -notin @('available', 'stopping', 'stopped')) { throw "Estado RDS no apto para pausar: $db." }
if ($db -eq 'available') {
    & aws rds stop-db-instance --region us-east-1 --db-instance-identifier $dbId --query 'DBInstance.DBInstanceIdentifier' --output text | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo detener RDS.' }
}
$applyArgs = @("-chdir=$awsRoot", 'apply', '-input=false', '-auto-approve', '-no-color', '-lock-timeout=5m', '-var=enable_temporary_nat=false', '-var=web_min_size=0', '-var=web_desired_capacity=0')
if ($haActive) { $applyArgs += '-var=tailscale_ha_controller_enabled=false' }
if ($backupMonitor) { $applyArgs += '-var=rds_backup_monitor_enabled=false' }
& terraform @applyArgs
if ($LASTEXITCODE -ne 0) { throw 'No se pudieron retirar los NAT; revisa y reintenta.' }
$overlay['enable_temporary_nat'] = $false
[IO.File]::WriteAllText($overlayPath, ($overlay | ConvertTo-Json -Depth 30), (New-Object Text.UTF8Encoding $false))
for ($i = 0; $i -lt 60; $i++) {
    $db = (& aws rds describe-db-instances --region us-east-1 --db-instance-identifier $dbId --query 'DBInstances[0].DBInstanceStatus' --output text | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo comprobar el estado final de RDS.' }
    if ($db -eq 'stopped') { break }
    if ($db -ne 'stopping') { throw "RDS pasó a un estado inesperado: $db." }
    Start-Sleep -Seconds 10
}
if ($db -ne 'stopped') { Write-Warning 'RDS sigue deteniéndose; comprueba su estado y el gasto.' }
foreach ($vmName in $azureRouters) {
    $vmState = @(& az vm get-instance-view -g andeslog-lab-rg -n $vmName --query 'instanceView.statuses[].code' -o tsv)
    if ($LASTEXITCODE -ne 0 -or $vmState -notcontains 'PowerState/deallocated') { Write-Warning "No se confirmó VM deallocated para $vmName; puede seguir facturando." }
}
Write-Host '[AndesLog] Pausa solicitada. ALB, gateway Azure y otros recursos conservados siguen generando cargos.'
Write-Host '[AndesLog] RDS se reinicia automáticamente después de siete días detenido; conserva cargos de almacenamiento.'
