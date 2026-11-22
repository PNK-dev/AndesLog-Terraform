# Non-secret address inventory. Device identities and authorization remain in Tailscale.
function Test-AndeslogTailscaleIPv4([string]$value) {
    $parsed = $null
    if (-not [Net.IPAddress]::TryParse($value, [ref]$parsed) -or $parsed.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork) { return $false }
    $bytes = $parsed.GetAddressBytes()
    return $bytes[0] -eq 100 -and $bytes[1] -ge 64 -and $bytes[1] -le 127 -and $parsed.ToString() -ceq $value
}

function Get-AndeslogTailscaleIPv4([string]$status) {
    $match = [regex]::Match($status, 'ANDESLOG_ROUTE_READY\s+name=\S*\s+ips=(?<ips>\S+)')
    if (-not $match.Success) { throw 'El router no devolvió una IP Tailscale verificable.' }
    $ipv4 = @($match.Groups['ips'].Value.Split(',') | Where-Object { Test-AndeslogTailscaleIPv4 $_ })
    if ($ipv4.Count -ne 1) { throw 'El router debe tener exactamente una IPv4 Tailscale verificable.' }
    return $ipv4[0]
}

function Read-AndeslogTailscaleAddresses([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    try { $content = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json -ErrorAction Stop } catch { throw 'El inventario de IP Tailscale no es JSON válido.' }
    if ($content.version -ne 1 -or -not $content.routers) { throw 'El inventario de IP Tailscale no tiene el formato esperado.' }
    $addresses = @{}
    foreach ($name in @('aws-a', 'aws-b', 'azure-a', 'azure-b', 'azure-c')) {
        $property = $content.routers.PSObject.Properties[$name]
        if (-not $property -or -not (Test-AndeslogTailscaleIPv4 ([string]$property.Value))) { throw "Falta una IPv4 válida para $name en el inventario Tailscale." }
        $addresses[$name] = [string]$property.Value
    }
    if (@($addresses.Values | Sort-Object -Unique).Count -ne 5) { throw 'Las cinco IPv4 Tailscale deben ser distintas.' }
    return $addresses
}

function Get-AndeslogTailscaleAddressDifferences([hashtable]$expected, [hashtable]$observed) {
    $differences = @()
    foreach ($name in @($observed.Keys | Sort-Object)) {
        if (-not $expected.ContainsKey($name) -or $expected[$name] -cne $observed[$name]) {
            $differences += "${name}: actual $($observed[$name]); esperada $($expected[$name])"
        }
    }
    return $differences
}

function Save-AndeslogTailscaleAddresses([string]$path, [hashtable]$observed) {
    foreach ($name in @('aws-a', 'aws-b', 'azure-a', 'azure-b', 'azure-c')) {
        if (-not $observed.ContainsKey($name) -or -not (Test-AndeslogTailscaleIPv4 $observed[$name])) { throw 'No se puede guardar un inventario incompleto de routers.' }
    }
    if (@($observed.Values | Sort-Object -Unique).Count -ne 5) { throw 'Las cinco IPv4 Tailscale deben ser distintas.' }
    $directory = Split-Path -Parent $path
    if (-not (Test-Path -LiteralPath $directory)) { New-Item -ItemType Directory -Path $directory -Force | Out-Null }
    $json = @{ version = 1; routers = $observed } | ConvertTo-Json -Depth 4
    # Never silently overwrite a prior reference, even if another process races.
    $stream = [IO.File]::Open($path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
    try {
        $writer = New-Object IO.StreamWriter($stream, (New-Object Text.UTF8Encoding $false))
        try { $writer.Write($json) } finally { $writer.Dispose() }
    } finally { $stream.Dispose() }
}
