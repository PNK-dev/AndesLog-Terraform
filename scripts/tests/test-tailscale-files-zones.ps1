#requires -Version 5.1
$ErrorActionPreference = 'Stop'
$script = Join-Path (Split-Path -Parent $PSScriptRoot) 'test-tailscale-files.ps1'
$global:filesHa = $true
$global:filesMissingB = $false
$global:filesProbed = @()
function global:Start-Sleep { param($Seconds) }
function global:terraform {
    $global:LASTEXITCODE = 0
    if ($args -contains 'files_private_ip') { return '10.20.11.4' }
    if ($args -contains 'web_auto_scaling_group_name') { return 'andeslog-lab-web-asg' }
    if ($args -contains 'tailscale_ha_settings') {
        if ($global:filesHa) { return '{"routes_active":true}' }
        return '{"routes_active":false}'
    }
    throw 'Salida Terraform inesperada.'
}
function global:az { $global:LASTEXITCODE = 0; return 'fdd833d2-a0d8-4af0-a8d6-efa6d6ce5912' }
function global:aws {
    $global:LASTEXITCODE = 0
    if ($args -contains 'get-caller-identity') { return '740512966122' }
    if ($args -contains 'describe-instances') {
        if ($global:filesMissingB) { return '[{"id":"i-aaaaaaaa","ip":"10.10.11.10"}]' }
        return '[{"id":"i-aaaaaaaa","ip":"10.10.11.10"},{"id":"i-bbbbbbbb","ip":"10.10.12.10"}]'
    }
    if ($args -contains 'describe-instance-information') { return 'Online' }
    if ($args -contains 'send-command') {
        $i = [Array]::IndexOf($args, '--instance-ids')
        $global:filesProbed += [string]$args[$i + 1]
        return '11111111-1111-1111-1111-111111111111'
    }
    if ($args -contains 'get-command-invocation') { return '{"Status":"Success","StandardOutputContent":"SMB_NEGOTIATE_OK\n"}' }
    throw 'Comando AWS inesperado.'
}
try {
    & $script
    if (($global:filesProbed -join ',') -cne 'i-aaaaaaaa,i-bbbbbbbb') { throw 'HA debe probar un nodo de cada subred.' }
    $global:filesProbed = @(); $global:filesHa = $false
    & $script
    if (($global:filesProbed -join ',') -cne 'i-aaaaaaaa') { throw 'La ruta anterior solo prueba app-a.' }
    $global:filesProbed = @(); $global:filesHa = $true; $global:filesMissingB = $true
    $blocked = $false
    try { & $script } catch { $blocked = $true }
    if (-not $blocked -or $global:filesProbed.Count -ne 0) { throw 'HA debe detenerse si falta una zona antes de ejecutar pruebas parciales.' }
    Write-Output 'SMB from ERP: both AZs, legacy mode and missing-zone guard passed.'
} finally {
    Remove-Item function:aws, function:az, function:terraform, function:Start-Sleep -ErrorAction SilentlyContinue
    Remove-Variable filesHa, filesMissingB, filesProbed -Scope Global -ErrorAction SilentlyContinue
}
