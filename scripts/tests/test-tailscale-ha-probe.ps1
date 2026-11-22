#requires -Version 5.1
$ErrorActionPreference = 'Stop'
$probe = Join-Path (Split-Path -Parent $PSScriptRoot) 'test-tailscale-ha.ps1'
$global:haSeen = @()
$global:haFailure = $false
function global:Start-Sleep { param($Seconds) }
function global:aws {
    $global:LASTEXITCODE = 0
    if ($args -contains 'send-command') {
        $global:haSeen += ,@($args)
        return '11111111-1111-1111-1111-111111111111'
    }
    if ($args -contains 'get-command-invocation') {
        if ($global:haFailure) { return '{"Status":"Failed","StandardOutputContent":""}' }
        return '{"Status":"Success","StandardOutputContent":"ANDESLOG_SMB_NEGOTIATE_OK\n"}'
    }
    throw 'Comando AWS inesperado en la prueba.'
}
try {
    & $probe -RouterIds 'i-aaaaaaaa,i-bbbbbbbb' -FilesIp '10.20.11.4'
    if ($global:haSeen.Count -ne 2) { throw 'Debe verificarse cada router por separado.' }
    foreach ($request in $global:haSeen) {
        $index = [Array]::IndexOf($request, '--timeout-seconds')
        if ($index -lt 0 -or $request[$index + 1] -ne 30) { throw 'SSM requiere al menos 30 segundos para la entrega.' }
    }
    $global:haFailure = $true
    $failed = $false
    try { & $probe -RouterIds 'i-aaaaaaaa,i-bbbbbbbb' -FilesIp '10.20.11.4' }
    catch { $failed = $true }
    if (-not $failed) { throw 'Una prueba fallida debe impedir la activación HA.' }
    Write-Output 'Tailscale HA probe: independent routers and failure stop passed.'
} finally {
    Remove-Item function:aws, function:Start-Sleep -ErrorAction SilentlyContinue
    Remove-Variable haSeen, haFailure -Scope Global -ErrorAction SilentlyContinue
}
