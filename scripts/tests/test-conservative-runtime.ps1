#requires -Version 5.1
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\conservative-runtime.ps1')
$dir = Join-Path ([IO.Path]::GetTempPath()) ('andeslog-conservative-test-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $dir | Out-Null
$file = Join-Path $dir 'settings.json'
$global:conservativeMode = 'valid'
$sample = @{}
foreach ($name in $script:AndeslogConservativeAllowed) { $sample[$name] = '' }
$sample['project'] = 'andeslog'
$sample['environment'] = 'lab'
$sample['aws_region'] = 'us-east-1'
$sample['external_erp_certificate_domain'] = 'erp.example.com'
$sample['external_erp_https_enabled'] = $true
$sample['erp_image_tag'] = 'img-test'
$sample['enable_tailscale_router'] = $true
$sample['enable_rds_backup_replication'] = $true
$global:conservativeValidJson = $sample | ConvertTo-Json -Compress
function global:terraform {
    $global:LASTEXITCODE = 0
    if ($args -contains 'init') { return }
    if ($args -contains 'output') {
        if ($global:conservativeMode -eq 'invalid') { return '{"aws_region":"us-east-1","rds_master_password":"secret"}' }
        if ($global:conservativeMode -eq 'incomplete') { return '{"aws_region":"us-east-1"}' }
        return $global:conservativeValidJson
    }
    throw 'Comando Terraform inesperado.'
}
try {
    Restore-AndeslogConservativeOverlay 'mock-root' $file
    $data = Get-Content -LiteralPath $file -Raw | ConvertFrom-Json
    if (-not $data.enable_rds_backup_replication -or $data.external_erp_certificate_domain -cne 'erp.example.com') { throw 'No se recuperó la configuración segura.' }
    Remove-Item -LiteralPath $file -Force
    $global:conservativeMode = 'invalid'; $blocked = $false
    try { Restore-AndeslogConservativeOverlay 'mock-root' $file } catch { $blocked = $true }
    if (-not $blocked -or (Test-Path -LiteralPath $file)) { throw 'No se debe escribir una configuración no reconocida.' }
    $global:conservativeMode = 'incomplete'; $blocked = $false
    try { Restore-AndeslogConservativeOverlay 'mock-root' $file } catch { $blocked = $true }
    if (-not $blocked -or (Test-Path -LiteralPath $file)) { throw 'No se debe escribir una configuración incompleta.' }
    Write-Output 'Conservative runtime: clone recovery, secret-key rejection and missing-settings checks passed.'
} finally {
    Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $dir -Force -ErrorAction SilentlyContinue
    Remove-Item function:terraform -ErrorAction SilentlyContinue
    Remove-Variable conservativeMode -Scope Global -ErrorAction SilentlyContinue
    Remove-Variable conservativeValidJson -Scope Global -ErrorAction SilentlyContinue
}
