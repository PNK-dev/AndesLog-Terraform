#requires -Version 5.1

function Resolve-AndeslogStableDns($settings, [string]$hostname, [string]$subscription) {
    if (-not $settings) { return $null }
    foreach ($key in @('subscription_id', 'erp_hostname', 'traffic_manager_name', 'recovery_mode')) {
        if ($settings.PSObject.Properties.Name -notcontains $key) { throw "Falta $key en el estado DNS." }
    }
    if ($settings.subscription_id -cne $subscription) { throw 'La suscripción no coincide con la entrada DNS persistente.' }
    if ($settings.erp_hostname -cne $hostname) { throw 'El subdominio indicado no coincide con la entrada DNS persistente.' }
    if ($settings.recovery_mode) { throw 'El DNS está en recuperación; no se puede iniciar el primario sin un failback controlado.' }
    return [pscustomobject]@{ hostname = [string]$settings.erp_hostname; profile = [string]$settings.traffic_manager_name }
}

function Resolve-AndeslogTrafficManagerName([string]$hostname, [string]$requested, $records) {
    $targets = @($records | Where-Object { $_.Type -eq 'CNAME' -and $_.Name.TrimEnd('.') -ieq $hostname.TrimEnd('.') } |
        ForEach-Object { ([string]$_.NameHost).TrimEnd('.').ToLowerInvariant() } | Sort-Object -Unique)
    if ($targets.Count -ne 1 -or $targets[0] -cnotmatch '^([a-z0-9]([a-z0-9-]*[a-z0-9])?)\.trafficmanager\.net$') {
        throw 'El CNAME público no apunta a un único perfil Traffic Manager. Revisa el DNS antes de iniciar el laboratorio.'
    }
    $profile = $Matches[1]
    if ($profile.Length -lt 3 -or $profile.Length -gt 63) { throw 'Nombre Traffic Manager inválido.' }
    if ($requested -and $requested.ToLowerInvariant() -cne $profile) { throw 'El perfil indicado no coincide con el CNAME público.' }
    return $profile
}
