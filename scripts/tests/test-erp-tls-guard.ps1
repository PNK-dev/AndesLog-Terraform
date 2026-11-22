#requires -Version 5.1
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\erp-tls-guard.ps1')

function Expect-Blocked([scriptblock]$Block) {
    $blocked = $false
    try { & $Block | Out-Null } catch { $blocked = $true }
    if (-not $blocked) { throw 'La configuración no segura debió rechazarse.' }
}

$new = Resolve-AndeslogManagedTls $true 'false' '' '' 'erp.example.com' 'Z123ABC' ''
if (-not $new.enabled -or $new.hostname -cne 'erp.example.com') { throw 'No se activó la configuración válida.' }
$restored = Resolve-AndeslogManagedTls $false 'true' 'erp.example.com' 'Z123ABC' '' '' 'existing-db'
if (-not $restored.enabled -or $restored.zone_id -cne 'Z123ABC') { throw 'No se preservó HTTPS desde el estado remoto.' }
Expect-Blocked { Resolve-AndeslogManagedTls $true 'false' '' '' 'erp.example.com' 'Z123ABC' 'existing-db' }
Expect-Blocked { Resolve-AndeslogManagedTls $true 'false' '' '' 'https://bad.example.com' 'Z123ABC' '' }
Expect-Blocked { Resolve-AndeslogManagedTls $true 'true' 'erp.example.com' 'Z123ABC' 'erp.other.com' 'Z123ABC' 'existing-db' }

function global:aws {
    $global:LASTEXITCODE = 0
    return (@{HostedZone=@{Name='example.com.'; Config=@{PrivateZone=$false}}; DelegationSet=@{NameServers=@('ns1.example.net.','ns2.example.net.','ns3.example.net.','ns4.example.net.')}} | ConvertTo-Json -Depth 5)
}
function global:Resolve-DnsName {
    param($Name, $Type, $Server, [switch]$DnsOnly)
    return @('ns1.example.net.','ns2.example.net.','ns3.example.net.','ns4.example.net.') | ForEach-Object { [pscustomobject]@{Type='NS'; Name='example.com'; NameHost=$_} }
}
try {
    Confirm-AndeslogDnsDelegation 'Z123ABC' 'erp.example.com'
    Expect-Blocked { Confirm-AndeslogDnsDelegation 'Z123ABC' 'erp.other.com' }
    function global:Resolve-DnsName {
        param($Name, $Type, $Server, [switch]$DnsOnly)
        return [pscustomobject]@{Type='NS'; Name='example.com'; NameHost='wrong.example.net.'}
    }
    Expect-Blocked { Confirm-AndeslogDnsDelegation 'Z123ABC' 'erp.example.com' }
} finally {
    Remove-Item function:aws, function:Resolve-DnsName -ErrorAction SilentlyContinue
}
Write-Output 'OK: HTTPS conserva el estado, bloquea transiciones inseguras y valida la delegación DNS.'
