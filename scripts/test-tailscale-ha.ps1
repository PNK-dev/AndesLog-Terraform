#requires -Version 5.1
param(
    [Parameter(Mandatory = $true)][string]$RouterIds,
    [Parameter(Mandatory = $true)][string]$FilesIp,
    [string]$AwsRegion = 'us-east-1'
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ids = @($RouterIds.Split(',') | Where-Object { $_ })
if ($ids.Count -ne 2 -or @($ids | Sort-Object -Unique).Count -ne 2) { throw 'Se requieren dos routers AWS distintos.' }
foreach ($id in $ids) { if ($id -notmatch '^i-[0-9a-f]{8,17}$') { throw 'Identificador de router no válido.' } }
$parsed = $null
if (-not [Net.IPAddress]::TryParse($FilesIp, [ref]$parsed) -or
    $parsed.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork -or -not $FilesIp.StartsWith('10.20.11.')) {
    throw 'La IP del endpoint Azure Files es inesperada.'
}
if ($AwsRegion -notmatch '^[a-z]{2}-[a-z]+-[0-9]+$') { throw 'Región AWS inválida.' }
$probe = (Get-Content -LiteralPath (Join-Path $PSScriptRoot 'tailscale_ha_probe.sh') -Raw).Replace('__FILES_IP__', $FilesIp).Replace("`r`n", "`n")
$temp = [IO.Path]::GetTempFileName()
try {
    $parameters = @{ commands = @($probe); executionTimeout = @('20') } | ConvertTo-Json -Compress
    [IO.File]::WriteAllText($temp, $parameters, (New-Object System.Text.UTF8Encoding $false))
    foreach ($id in $ids) {
        $commandId = (& aws ssm send-command --region $AwsRegion --document-name AWS-RunShellScript --instance-ids $id --timeout-seconds 30 --parameters "file://$temp" --query Command.CommandId --output text | Out-String).Trim()
        if ($LASTEXITCODE -ne 0 -or $commandId -notmatch '^[0-9a-f-]{36}$') { throw "No se pudo iniciar la comprobación del router $id." }
        $success = $false
        for ($attempt = 0; $attempt -lt 30; $attempt++) {
            Start-Sleep -Seconds 2
            $raw = & aws ssm get-command-invocation --region $AwsRegion --command-id $commandId --instance-id $id --output json 2>$null
            if ($LASTEXITCODE -ne 0) { continue }
            $result = ($raw | Out-String) | ConvertFrom-Json
            if ($result.Status -eq 'Success' -and $result.StandardOutputContent -match '(?m)^ANDESLOG_SMB_NEGOTIATE_OK\s*$') { $success = $true; break }
            if ($result.Status -in @('Failed', 'Cancelled', 'TimedOut', 'Undeliverable', 'Terminated')) { throw "Falló la negociación SMB desde el router $id; revisa rutas y permisos Tailscale." }
        }
        if (-not $success) { throw "El router $id no confirmó la negociación SMB a tiempo." }
        Write-Host "[Tailscale] Negociación SMB comprobada desde $id."
    }
} finally {
    if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
}
