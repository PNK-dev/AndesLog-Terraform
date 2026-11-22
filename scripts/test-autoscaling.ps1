#requires -Version 5.1
<#
.SYNOPSIS
  Comprueba escalado real por CPU y retorno automatico del ASG del ERP.
.DESCRIPTION
  Genera CPU sintetica (85%, hasta 15 min) solo en los nodos iniciales mediante
  SSM. No simula alarmas ni modifica capacidad, politica o limites. Comprueba
  actividades causadas por las alarmas, nuevo target sano y retorno automatico.
  No es una medicion de capacidad HTTP; para eso usa load-test.ps1.
.EXAMPLE
  .\scripts\test-autoscaling.ps1 -Execute
#>
[CmdletBinding()]
param(
    [switch]$Execute,
    [ValidateRange(5,15)][int]$ScaleOutTimeoutMinutes = 12,
    [ValidateRange(5,25)][int]$ScaleInTimeoutMinutes = 25
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'autoscaling-observation.ps1')
. (Join-Path $PSScriptRoot 'failover-readiness.ps1')
. (Join-Path $PSScriptRoot 'entrypoint-settings.ps1')
if (-not $Execute) { throw 'Indica -Execute para generar CPU controlada en los nodos ERP. Se puede crear temporalmente una instancia adicional.' }
if ($ScaleOutTimeoutMinutes + $ScaleInTimeoutMinutes -gt 40) { throw 'El tiempo total de observacion no puede superar 40 minutos.' }
if (-not $env:TF_CLOUD_ORGANIZATION) { $env:TF_CLOUD_ORGANIZATION = 'AndesLog' }
$repo = Split-Path -Parent $PSScriptRoot
$awsRoot = Join-Path $repo 'environments\lab\aws'
$script:region = ''
$unit = 'andeslog-asg-probe-' + [guid]::NewGuid().ToString('N').Substring(0,12)
$script:worker = $null
$script:samples = New-Object 'System.Collections.Generic.List[object]'
$script:journal = New-Object 'System.Collections.Generic.List[object]'
$originalIds = @()
$startAttempted = $false
$loadStopped = $false
$success = $false
$failure = ''
$reportPath = ''
$report = [ordered]@{ Kind='real-cpu-target-tracking'; StartedUtc=[datetime]::UtcNow.ToString('o'); ScaleOutVerified=$false; ScaleInVerified=$false; LoadStopped=$false; Error=$null }

function Invoke-ScalingAws([string[]]$Arguments) {
    $previous = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $raw = & aws @Arguments --region $script:region --output json --no-cli-pager --cli-read-timeout 20 --cli-connect-timeout 10 2>&1 | Out-String
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $previous }
    if ($code -ne 0) { throw "AWS fallo ($code): $raw" }
    if ($raw.Trim()) { return $raw | ConvertFrom-Json }
}
function Get-ScalingOutput([string]$Name) {
    $previous = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $raw = & terraform "-chdir=$awsRoot" output -raw $Name 2>&1 | Out-String
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $previous }
    if ($code -ne 0) { throw "No se pudo obtener el output $Name`: $raw" }
    return $raw.Trim()
}
function Get-ScalingGroup {
    $result = Invoke-ScalingAws @('autoscaling','describe-auto-scaling-groups','--auto-scaling-group-names',$script:groupName)
    if (@($result.AutoScalingGroups).Count -ne 1) { throw 'No se encontro exactamente un ASG.' }
    return $result.AutoScalingGroups[0]
}
function Get-ScalingHealthyIds {
    $result = Invoke-ScalingAws @('elbv2','describe-target-health','--target-group-arn',$script:targetArn)
    return @($result.TargetHealthDescriptions | Where-Object { $_.TargetHealth.State -eq 'healthy' } | ForEach-Object { $_.Target.Id })
}
function Receive-ScalingProbes {
    if ($null -eq $script:worker) { return }
    foreach ($probe in @(Receive-Job -Job $script:worker -ErrorAction Stop)) { $script:samples.Add($probe) }
    if ($script:worker.State -ne 'Running') { throw 'El monitor independiente de readiness se detuvo.' }
    if (@($script:samples | Where-Object { -not $_.Ok }).Count -gt 0) { throw 'Readiness fallo durante la prueba; se detiene la carga y se conserva el diagnostico.' }
}
function Invoke-ScalingShell([string[]]$Ids, [string]$Command, [string]$Marker) {
    # JSON file avoids native quoting changes between Windows PowerShell and pwsh.
    $inputFile = Join-Path $script:work ($Marker + '.json')
    $request = @{ DocumentName='AWS-RunShellScript'; InstanceIds=$Ids; TimeoutSeconds=30; MaxConcurrency=[string]$Ids.Count; MaxErrors='0'; Parameters=@{ commands=@($Command); executionTimeout=@('45') }; Comment="AndesLog autoscaling $Marker $unit" }
    [IO.File]::WriteAllText($inputFile, ($request | ConvertTo-Json -Depth 6), (New-Object Text.UTF8Encoding $false))
    $sent = Invoke-ScalingAws @('ssm','send-command','--cli-input-json',("file://"+$inputFile))
    $commandId = [string]$sent.Command.CommandId
    $timer = [Diagnostics.Stopwatch]::StartNew()
    while ($timer.Elapsed.TotalSeconds -lt 100) {
        $reply = Invoke-ScalingAws @('ssm','list-command-invocations','--command-id',$commandId,'--details')
        $invocations = @($reply.CommandInvocations)
        $failed = @($invocations | Where-Object { $_.Status -notin @('Pending','InProgress','Delayed','Success') })
        if ($failed.Count) { throw "La orden SSM $Marker fallo en $($failed.InstanceId -join ','): $($failed.Status -join ',')." }
        if ($invocations.Count -eq $Ids.Count -and @($invocations | Where-Object { $_.Status -ne 'Success' }).Count -eq 0) {
            foreach ($invocation in $invocations) {
                if (@($invocation.CommandPlugins | Where-Object { $_.ResponseCode -eq 0 -and $_.Output -match [regex]::Escape($Marker) }).Count -ne 1) { throw "SSM no devolvio la evidencia $Marker en cada nodo." }
            }
            return
        }
        Start-Sleep -Seconds 2
    }
    throw "No se confirmo la orden SSM $Marker. El limite remoto sigue activo."
}
function Wait-ScalingChange([int]$Capacity, [int]$Minutes, [datetime]$Since, [string[]]$Alarms, [switch]$RequireNew) {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    while ($timer.Elapsed.TotalMinutes -lt $Minutes) {
        Receive-ScalingProbes
        $current = Get-ScalingGroup
        $healthy = @(Get-ScalingHealthyIds)
        $activityResponse = Invoke-ScalingAws @('autoscaling','describe-scaling-activities','--auto-scaling-group-name',$script:groupName,'--max-records','50')
        $activities = @($activityResponse.Activities)
        $entry = [pscustomobject]@{ Utc=[datetime]::UtcNow.ToString('o'); Desired=$current.DesiredCapacity; HealthyIds=$healthy; Nodes=@($current.Instances | Select-Object InstanceId,AvailabilityZone,LifecycleState,HealthStatus) }
        $script:journal.Add($entry)
        Write-Host "ASG: desired=$($current.DesiredCapacity); targets sanos=$($healthy.Count); esperando=$Capacity; $([int]$timer.Elapsed.TotalSeconds)s."
        if ($current.DesiredCapacity -gt $script:originalMaximum) { throw 'El maximo de capacidad cambio durante la prueba.' }
        $fleetOk = Test-AndeslogScalingFleet $current $healthy $Capacity $script:initialIds -RequireNewInstance:$RequireNew
        $causeOk = Test-AndeslogScalingActivity $activities $Alarms $Since
        if ($fleetOk -and $causeOk) { return $activities }
        Start-Sleep -Seconds 15
    }
    throw "No se verifico capacidad $Capacity con actividad de la politica dentro de $Minutes minutos."
}

try {
    foreach ($tool in @('aws','terraform')) { if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) { throw "Falta $tool en PATH." } }
    Select-AndeslogAwsSession
    $script:region = Get-ScalingOutput 'aws_region'
    $script:groupName = Get-ScalingOutput 'web_auto_scaling_group_name'
    $script:targetArn = Get-ScalingOutput 'web_target_group_arn'
    $url = (Get-ScalingOutput 'erp_public_url').TrimEnd('/') + '/api/health/ready'
    $account = [string](Invoke-ScalingAws @('sts','get-caller-identity')).Account
    $group = Get-ScalingGroup
    $policies = Invoke-ScalingAws @('autoscaling','describe-policies','--auto-scaling-group-name',$script:groupName)
    $cpuPolicies = @($policies.ScalingPolicies | Where-Object { $_.PolicyType -eq 'TargetTrackingScaling' -and $_.TargetTrackingConfiguration.PredefinedMetricSpecification.PredefinedMetricType -eq 'ASGAverageCPUUtilization' })
    if ($cpuPolicies.Count -ne 1) { throw 'Se requiere exactamente una politica de CPU.' }
    $policy = $cpuPolicies[0]
    Assert-AndeslogScalingBaseline $group $policy @(Get-ScalingHealthyIds) $account
    $originalIds = @($group.Instances.InstanceId)
    $script:initialIds = $originalIds
    $script:originalMaximum = [int]$group.MaxSize
    $baseline = [int]$group.DesiredCapacity
    $managed = Invoke-ScalingAws @('ssm','describe-instance-information','--filters',('Key=InstanceIds,Values='+($originalIds -join ',')))
    if (@($managed.InstanceInformationList | Where-Object { $_.PingStatus -eq 'Online' }).Count -ne $originalIds.Count) { throw 'Todos los nodos iniciales deben estar Online en SSM.' }
    $instances = Invoke-ScalingAws (@('ec2','describe-instances','--instance-ids') + $originalIds)
    foreach ($node in @($instances.Reservations.Instances)) {
        if ($node.Monitoring.State -ne 'enabled') { throw 'La prueba requiere detailed monitoring habilitado en los nodos iniciales.' }
    }
    $alarmReply = Invoke-ScalingAws (@('cloudwatch','describe-alarms','--alarm-names') + @($policy.Alarms.AlarmName))
    $highNames = @($alarmReply.MetricAlarms | Where-Object { $_.ComparisonOperator -like 'GreaterThan*' } | ForEach-Object { $_.AlarmName })
    $lowNames = @($alarmReply.MetricAlarms | Where-Object { $_.ComparisonOperator -like 'LessThan*' } | ForEach-Object { $_.AlarmName })
    if (-not $highNames.Count -or -not $lowNames.Count) { throw 'No se identificaron las alarmas High/Low reales de target tracking.' }
    $script:work = Join-Path (Join-Path $repo '.lab-runtime') $unit
    New-Item -ItemType Directory -Path $script:work -Force | Out-Null
    $reportPath = Join-Path $script:work 'result.json'
    $report.Account=$account; $report.Region=$script:region; $report.Group=$script:groupName; $report.Policy=$policy; $report.InitialGroup=$group; $report.Url=$url
    Write-Host "CPU sintetica 85%, $($originalIds.Count) nodos, maximo $($ScaleOutTimeoutMinutes*60)s. ASG $baseline -> $($baseline+1) -> $baseline. No se modifica la politica ni la capacidad."
    # The low alarm requires sustained low CPU; ALB then drains connections
    # for up to 300 seconds. Observe both phases without shortening draining.
    $probeDuration = ($ScaleOutTimeoutMinutes + $ScaleInTimeoutMinutes) * 60 + 120
    $script:worker = Start-AndeslogReadinessWorker $url $probeDuration 1000
    Wait-AndeslogInitialReadiness $script:worker
    $loadStarted = [datetime]::UtcNow
    $startAttempted = $true
    Invoke-ScalingShell $originalIds (New-AndeslogScalingStartCommand $unit ($ScaleOutTimeoutMinutes*60)) 'ANDESLOG_CPU_PROBE_STARTED'
    $report.ScaleOutActivities = @(Wait-ScalingChange ($baseline+1) $ScaleOutTimeoutMinutes $loadStarted $highNames -RequireNew)
    $report.ScaleOutVerified = $true
    $loadEnding = [datetime]::UtcNow
    Invoke-ScalingShell $originalIds (New-AndeslogScalingStopCommand $unit) 'ANDESLOG_CPU_PROBE_STOPPED'
    $loadStopped = $true
    Write-Host 'Carga detenida. Esperando reduccion automatica por la alarma Low, sin cambiar desired capacity.'
    $report.ScaleInActivities = @(Wait-ScalingChange $baseline $ScaleInTimeoutMinutes $loadEnding $lowNames)
    $report.ScaleInVerified = $true
    Receive-ScalingProbes
    $success = $true
} catch {
    $failure = $_.Exception.Message
} finally {
    if ($startAttempted -and -not $loadStopped) {
        try {
            Invoke-ScalingShell $originalIds (New-AndeslogScalingStopCommand $unit) 'ANDESLOG_CPU_PROBE_STOPPED'
            $loadStopped = $true
        } catch { Write-Warning "No se confirmo limpieza SSM: $($_.Exception.Message). El servicio termina por RuntimeMaxSec y mata todo su grupo de procesos." }
    }
    if ($null -ne $script:worker) {
        foreach ($probe in @(Receive-Job -Job $script:worker -ErrorAction SilentlyContinue)) { $script:samples.Add($probe) }
        Stop-AndeslogReadinessWorker $script:worker
    }
    if (@($script:samples | Where-Object { -not $_.Ok }).Count -gt 0) {
        $success = $false
        if (-not $failure) { $failure = 'Se observaron errores de readiness al finalizar la prueba.' }
    }
    $report.LoadStopped=$loadStopped; $report.CompletedUtc=[datetime]::UtcNow.ToString('o'); $report.Success=$success; $report.Error=$failure
    $report.Readiness=@{ Total=$script:samples.Count; Failed=@($script:samples | Where-Object { -not $_.Ok }).Count }
    $report.Observations=@($script:journal.ToArray())
    if ($reportPath) {
        try {
            $report.FinalGroup = Get-ScalingGroup
            $report.CpuMetrics = Invoke-ScalingAws @('cloudwatch','get-metric-statistics','--namespace','AWS/EC2','--metric-name','CPUUtilization','--dimensions',("Name=AutoScalingGroupName,Value="+$script:groupName),'--start-time',$report.StartedUtc,'--end-time',$report.CompletedUtc,'--period','60','--statistics','Average')
        } catch { $report.FinalReadError=$_.Exception.Message }
        [IO.File]::WriteAllText($reportPath, ($report | ConvertTo-Json -Depth 20), (New-Object Text.UTF8Encoding $false))
        Write-Host "Evidencia: $reportPath"
    }
}
if (-not $success) { throw "$failure No se atribuye ningun resultado manual al autoescalado. Revisa el ASG antes de dejarlo activo; el script no fuerza la reduccion de capacidad." }
Write-Host "Autoescalado verificado: politica real $baseline -> $($baseline+1) -> $baseline; nuevo target sano, dos AZ y readiness sin errores."
