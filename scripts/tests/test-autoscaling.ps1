#requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\autoscaling-observation.ps1')
$passed = 0
function Check([bool]$Condition, [string]$Description) {
    if (-not $Condition) { throw $Description }
    $script:passed++
}
function Reject([scriptblock]$Action, [string]$Description) {
    $rejected = $false
    try { & $Action } catch { $rejected = $true }
    Check $rejected $Description
}
function New-Node([string]$Id, [string]$Zone) {
    return [pscustomobject]@{ InstanceId=$Id; AvailabilityZone=$Zone; LifecycleState='InService'; HealthStatus='Healthy'; ProtectedFromScaleIn=$false }
}
$group = [pscustomobject]@{
    AutoScalingGroupARN='arn:aws:autoscaling:us-east-1:123456789012:autoScalingGroup:uuid:autoScalingGroupName/andeslog-lab-web-asg'
    Tags=@([pscustomobject]@{ Key='Project'; Value='AndesLog' }); SuspendedProcesses=@()
    DesiredCapacity=2; MinSize=2; MaxSize=3
    Instances=@((New-Node 'i-a' 'zone-a'),(New-Node 'i-b' 'zone-b'))
}
$policy=[pscustomobject]@{
    PolicyType='TargetTrackingScaling'; Alarms=@('high','low')
    TargetTrackingConfiguration=[pscustomobject]@{
        PredefinedMetricSpecification=[pscustomobject]@{ PredefinedMetricType='ASGAverageCPUUtilization' }
        TargetValue=60; DisableScaleIn=$false
    }
}
Assert-AndeslogScalingBaseline $group $policy @('i-a','i-b') '123456789012'
Check $true 'Baseline valida rechazada.'
Reject { Assert-AndeslogScalingBaseline $group $policy @('i-a','i-b') '000000000000' } 'Se acepto cuenta distinta.'
$group.MaxSize=8
Reject { Assert-AndeslogScalingBaseline $group $policy @('i-a','i-b') '123456789012' } 'Se acepto capacidad sin limite acotado.'
$group.MaxSize=3
Reject { Assert-AndeslogScalingBaseline $group $policy @('i-a') '123456789012' } 'Se acepto target inicial no sano.'
$policy.TargetTrackingConfiguration.DisableScaleIn=$true
Reject { Assert-AndeslogScalingBaseline $group $policy @('i-a','i-b') '123456789012' } 'Se acepto scale-in desactivado.'
$policy.TargetTrackingConfiguration.DisableScaleIn=$false

$start=[datetime]'2026-11-18T10:00:00Z'
$activity=[pscustomobject]@{ StatusCode='Successful'; StartTime=$start.AddMinutes(3); Cause='monitor alarm TargetTracking-cpu-AlarmHigh in state ALARM triggered policy cpu' }
Check (Test-AndeslogScalingActivity @($activity) @('TargetTracking-cpu-AlarmHigh') $start) 'No reconocio disparo de alarma real.'
$activity.Cause='A user request update desired capacity from 2 to 3.'
Check (-not (Test-AndeslogScalingActivity @($activity) @('TargetTracking-cpu-AlarmHigh') $start)) 'Una actualizacion manual se acepto como politica.'
$activity.Cause='monitor alarm TargetTracking-cpu-AlarmHigh in state ALARM triggered policy cpu'
$activity.StartTime=$start.AddMinutes(-3)
Check (-not (Test-AndeslogScalingActivity @($activity) @('TargetTracking-cpu-AlarmHigh') $start)) 'Actividad antigua aceptada.'
$activity.StartTime=$start.AddMinutes(3); $activity.StatusCode='Failed'
Check (-not (Test-AndeslogScalingActivity @($activity) @('TargetTracking-cpu-AlarmHigh') $start)) 'Actividad fallida aceptada.'

$group.DesiredCapacity=3; $group.Instances += New-Node 'i-c' 'zone-a'
Check (Test-AndeslogScalingFleet $group @('i-a','i-b','i-c') 3 @('i-a','i-b') -RequireNewInstance) 'Nueva flota sana no reconocida.'
Check (-not (Test-AndeslogScalingFleet $group @('i-a','i-b') 3 @('i-a','i-b') -RequireNewInstance)) 'Nueva instancia sin ALB sano fue aceptada.'
$group.Instances[2].LifecycleState='Pending'
Check (-not (Test-AndeslogScalingFleet $group @('i-a','i-b','i-c') 3 @('i-a','i-b') -RequireNewInstance)) 'Instancia Pending aceptada.'
$group.Instances[2].LifecycleState='InService'
Check (-not (Test-AndeslogScalingFleet $group @('i-a','i-b','i-c') 3 @('i-a','i-b','i-c') -RequireNewInstance)) 'Flota sin instancia nueva aceptada como scale-out.'
$group.DesiredCapacity=2; $group.Instances=@((New-Node 'i-a' 'zone-a'),(New-Node 'i-c' 'zone-a'))
Check (-not (Test-AndeslogScalingFleet $group @('i-a','i-c') 2 @('i-a','i-b'))) 'Retorno que pierde Multi-AZ fue aceptado.'

Reject { New-AndeslogScalingStartCommand 'bad; command' 600 } 'Se acepto inyeccion en nombre de unidad.'
Reject { New-AndeslogScalingStartCommand 'andeslog-asg-probe-123456abcdef' 3600 } 'Se acepto carga mayor a 15 minutos.'
$command=New-AndeslogScalingStartCommand 'andeslog-asg-probe-123456abcdef' 600
Check ($command.Contains('RuntimeMaxSec=600') -and $command.Contains('KillMode=control-group') -and $command.Contains('cores * 85')) 'Faltan limites de tiempo, descendientes o CPU.'
foreach ($file in @('test-autoscaling.ps1','autoscaling-observation.ps1')) {
    $tokens=$null; $errors=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot "..\$file"),[ref]$tokens,[ref]$errors)
    Check ($errors.Count -eq 0) "Sintaxis invalida: $file`: $errors"
}
. (Join-Path $PSScriptRoot '..\entrypoint-settings.ps1')
$savedProfile=$env:AWS_PROFILE; $savedRegion=$env:AWS_REGION; $savedDefaultRegion=$env:AWS_DEFAULT_REGION
$script:sessionCalls=New-Object 'System.Collections.Generic.List[string]'
$script:defaultWorks=$true
function aws {
    $script:sessionCalls.Add(($args -join ' '))
    if ($script:defaultWorks -or $args -contains '--profile') {
        $global:LASTEXITCODE=0
        return '740512966122'
    }
    $global:LASTEXITCODE=1
}
try {
    $env:AWS_PROFILE=$null
    Select-AndeslogAwsSession
    Check (-not $env:AWS_PROFILE -and $script:sessionCalls.Count -eq 1) 'La sesion default valida fue reemplazada innecesariamente.'
    $script:sessionCalls.Clear(); $script:defaultWorks=$false
    Select-AndeslogAwsSession
    Check ($env:AWS_PROFILE -eq 'andeslog-academy' -and $script:sessionCalls.Count -eq 2) 'No se utilizo el perfil valido cuando default fallo.'
    $script:sessionCalls.Clear(); $env:AWS_PROFILE='explicit-session'
    Select-AndeslogAwsSession
    Check ($env:AWS_PROFILE -eq 'explicit-session' -and $script:sessionCalls.Count -eq 0) 'Se reemplazo el perfil explicito.'
} finally {
    $env:AWS_PROFILE=$savedProfile; $env:AWS_REGION=$savedRegion; $env:AWS_DEFAULT_REGION=$savedDefaultRegion
    Remove-Item Function:\aws
}
Write-Host "OK: $passed comprobaciones locales del autoescalado; sin llamadas cloud."
