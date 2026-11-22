#requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$source = Join-Path $PSScriptRoot '..\lab.ps1'
$tokens = $null; $errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($source, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw 'No se pudo analizar lab.ps1.' }
$definition = @($ast.FindAll({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'PublishAzureZip' }, $true))
if ($definition.Count -ne 1) { throw 'No se encontró PublishAzureZip.' }
Invoke-Expression $definition[0].Extent.Text
$global:attempts = 0; $global:mode = 'transient'
function Say([string]$message) {}
function Start-Sleep([int]$Seconds) {}
function az {
    $global:attempts++
    if ($global:mode -eq 'transient' -and $global:attempts -lt 3) { $global:LASTEXITCODE = 1; return 'Deployment endpoint responded with status code 503' }
    if ($global:mode -eq 'forbidden') { $global:LASTEXITCODE = 1; return 'Status Code: 403' }
    $global:LASTEXITCODE = 0; return ''
}
try {
    PublishAzureZip @('functionapp', 'deployment')
    if ($global:attempts -ne 3) { throw 'No se reintentó el error 503.' }
    $global:mode = 'forbidden'; $global:attempts = 0; $blocked = $false
    try { PublishAzureZip @('functionapp', 'deployment') } catch { $blocked = $true }
    if (-not $blocked -or $global:attempts -ne 1) { throw 'Un error 403 debe detenerse sin reintentos.' }
    Write-Host 'OK: el error 503 se reintenta y otros errores detienen la publicación.'
} finally {
    Remove-Item function:az -ErrorAction SilentlyContinue
    Remove-Variable attempts, mode -Scope Global -ErrorAction SilentlyContinue
}
