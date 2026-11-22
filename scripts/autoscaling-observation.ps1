#requires -Version 5.1
# Pure checks shared by the live scaling test and its offline regression tests.
function Assert-AndeslogScalingBaseline($Group, $Policy, [string[]]$HealthyIds, [string]$Account) {
    if ($Group.AutoScalingGroupARN -notmatch (':'+[regex]::Escape($Account)+':autoScalingGroup:')) { throw 'El ASG no pertenece a la cuenta autenticada.' }
    if (@($Group.Tags | Where-Object { $_.Key -eq 'Project' -and $_.Value -eq 'AndesLog' }).Count -ne 1) { throw 'El ASG no esta etiquetado como AndesLog.' }
    if ($Group.DesiredCapacity -lt 2 -or $Group.MinSize -ne $Group.DesiredCapacity -or $Group.MaxSize -ne ($Group.DesiredCapacity+1) -or $Group.MaxSize -gt 4) {
        throw 'La prueba exige minimo=desired (al menos 2) y maximo=desired+1 (hasta 4); no cambiara esos limites.'
    }
    if (@($Group.SuspendedProcesses).Count -ne 0) { throw 'El ASG tiene procesos suspendidos.' }
    if (@($Group.Instances).Count -ne $Group.DesiredCapacity -or @($Group.Instances | Where-Object { $_.LifecycleState -ne 'InService' -or $_.HealthStatus -ne 'Healthy' -or $_.ProtectedFromScaleIn -or $_.InstanceId -notin $HealthyIds }).Count) {
        throw 'Todos los nodos deben estar sanos, InService, sin proteccion de scale-in y registrados en el ALB.'
    }
    if (@($Group.Instances.AvailabilityZone | Select-Object -Unique).Count -lt 2) { throw 'La flota inicial debe ocupar al menos dos zonas.' }
    if ($Policy.PolicyType -ne 'TargetTrackingScaling' -or $Policy.TargetTrackingConfiguration.PredefinedMetricSpecification.PredefinedMetricType -ne 'ASGAverageCPUUtilization' -or $Policy.TargetTrackingConfiguration.TargetValue -ne 60 -or $Policy.TargetTrackingConfiguration.DisableScaleIn) {
        throw 'Se requiere la politica CPU target-tracking al 60%, con scale-in habilitado.'
    }
    if (@($Policy.Alarms).Count -lt 2) { throw 'No aparecen las alarmas administradas por la politica.' }
}

function Test-AndeslogScalingActivity([object[]]$Activities, [string[]]$AlarmNames, [datetime]$Since) {
    foreach ($activity in $Activities) {
        if ($activity.StatusCode -ne 'Successful' -or ([datetime]$activity.StartTime).ToUniversalTime() -lt $Since.ToUniversalTime()) { continue }
        foreach ($alarmName in $AlarmNames) {
            if ([string]$activity.Cause -match [regex]::Escape($alarmName)) { return $true }
        }
    }
    return $false
}

function Test-AndeslogScalingFleet($Group, [string[]]$HealthyIds, [int]$ExpectedCapacity, [string[]]$OriginalIds, [switch]$RequireNewInstance) {
    $nodes = @($Group.Instances)
    if ($Group.DesiredCapacity -ne $ExpectedCapacity -or $nodes.Count -ne $ExpectedCapacity) { return $false }
    if (@($nodes | Where-Object { $_.LifecycleState -ne 'InService' -or $_.HealthStatus -ne 'Healthy' -or $_.InstanceId -notin $HealthyIds }).Count) { return $false }
    if (@($nodes.AvailabilityZone | Select-Object -Unique).Count -lt 2) { return $false }
    if ($RequireNewInstance -and @($nodes | Where-Object { $_.InstanceId -notin $OriginalIds }).Count -lt 1) { return $false }
    return $true
}

function New-AndeslogScalingStartCommand([string]$Unit, [int]$DurationSeconds) {
    if ($Unit -notmatch '^andeslog-asg-probe-[0-9a-f]{12}$' -or $DurationSeconds -lt 60 -or $DurationSeconds -gt 900) { throw 'Carga de prueba fuera de los limites permitidos.' }
    # A transient cgroup limits aggregate CPU to 85% of the online vCPUs. Its
    # hard deadline also cleans up children if the terminal or network is lost.
    return @'
set -eu
cores=$(nproc)
test "$cores" -ge 1 && test "$cores" -le 8
quota=$((cores * 85))
systemd-run --unit=__UNIT__ --collect --property=RuntimeMaxSec=__SECONDS__ --property=TimeoutStopSec=5 --property=KillMode=control-group --property=Nice=10 --property=CPUQuota=${quota}% /bin/sh -c 'trap "exit 0" TERM INT; for cpu in $(seq 1 $(nproc)); do yes > /dev/null & done; wait'
systemctl is-active --quiet __UNIT__
printf 'ANDESLOG_CPU_PROBE_STARTED\n'
'@.Replace('__UNIT__', $Unit).Replace('__SECONDS__', [string]$DurationSeconds)
}

function New-AndeslogScalingStopCommand([string]$Unit) {
    if ($Unit -notmatch '^andeslog-asg-probe-[0-9a-f]{12}$') { throw 'Nombre de servicio de prueba invalido.' }
    return "systemctl stop $Unit 2>/dev/null || true; if systemctl is-active --quiet $Unit; then exit 1; fi; printf 'ANDESLOG_CPU_PROBE_STOPPED\n'"
}
