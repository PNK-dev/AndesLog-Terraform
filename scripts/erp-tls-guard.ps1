#requires -Version 5.1
Set-StrictMode -Version Latest

function Resolve-AndeslogManagedTls {
    param(
        [bool]$Requested,
        [string]$ExistingEnabled,
        [string]$ExistingHostname,
        [string]$ExistingZoneId,
        [string]$Hostname,
        [string]$ZoneId,
        [string]$ExistingDatabase
    )
    if ($ExistingEnabled -notin @('', 'true', 'false')) { throw 'No se pudo confirmar el modo HTTPS existente.' }
    if ($ExistingEnabled -eq 'true') {
        if (-not $ExistingHostname -or -not $ExistingZoneId) { throw 'Faltan datos HTTPS en el estado remoto; no se modificará la infraestructura.' }
        if (($Hostname -and $Hostname -cne $ExistingHostname) -or ($ZoneId -and $ZoneId -cne $ExistingZoneId)) {
            throw 'Cambiar el dominio o la zona de un ERP activo requiere un procedimiento de transición; no se modificará la infraestructura.'
        }
        $Requested = $true
        $Hostname = $ExistingHostname
        $ZoneId = $ExistingZoneId
    }
    if ($Requested) {
        if ($Hostname -cnotmatch '^(?=.{1,253}$)[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$' -or
            @($Hostname.Split('.') | Where-Object { $_.Length -gt 63 }).Count -gt 0 -or $ZoneId -cnotmatch '^Z[A-Z0-9]+$') {
            throw 'HTTPS requiere un nombre DNS válido en minúsculas y el ID de una zona pública Route 53 existente.'
        }
        if ($ExistingDatabase -and $ExistingEnabled -ne 'true') {
            throw 'El ERP HTTP existente requiere una migración HTTPS específica y probada; Deploy se detiene antes de modificarlo.'
        }
    }
    return @{ enabled = $Requested; hostname = $Hostname; zone_id = $ZoneId }
}

function Confirm-AndeslogDnsDelegation {
    param([string]$ZoneId, [string]$Hostname, [string]$Region = 'us-east-1')
    try {
        $raw = & aws route53 get-hosted-zone --id $ZoneId --output json --no-cli-pager 2>$null
        if ($LASTEXITCODE -ne 0) { throw 'zone lookup failed' }
        $zone = ($raw | Out-String) | ConvertFrom-Json -ErrorAction Stop
        if ($zone.HostedZone.Config.PrivateZone -ne $false -or -not $zone.HostedZone.Name) { throw 'zone invalid' }
        $name = ([string]$zone.HostedZone.Name).TrimEnd('.').ToLowerInvariant()
        if ($Hostname -cne $name -and -not $Hostname.EndsWith(".$name", [StringComparison]::Ordinal)) { throw 'hostname outside zone' }
        $expected = @($zone.DelegationSet.NameServers | ForEach-Object { ([string]$_).TrimEnd('.').ToLowerInvariant() } | Sort-Object -Unique)
        if ($expected.Count -ne 4) { throw 'nameservers invalid' }
        $actual = @(Resolve-DnsName -Name $name -Type NS -Server '1.1.1.1' -DnsOnly -ErrorAction Stop |
            Where-Object { $_.Type -eq 'NS' -and $_.Name -ieq $name } |
            ForEach-Object { ([string]$_.NameHost).TrimEnd('.').ToLowerInvariant() } | Sort-Object -Unique)
        if ($actual.Count -ne 4 -or @(Compare-Object $expected $actual).Count -ne 0) { throw 'delegation mismatch' }
    } catch {
        throw 'La zona Route 53 pública no está accesible o aún no está delegada por el registrador. Revisa su ID, el dominio y los cuatro servidores NS; Deploy se detiene antes de modificar recursos.'
    }
}
