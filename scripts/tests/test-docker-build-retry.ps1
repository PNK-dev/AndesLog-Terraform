#requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$tokens=$null; $errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot '..\lab.ps1'),[ref]$tokens,[ref]$errors)
if ($errors.Count) { throw 'Sintaxis invalida en lab.ps1.' }
$definition=$ast.Find({param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'InvokeDockerBuild'},$true)
. ([scriptblock]::Create($definition.Extent.Text))
$global:attempts=0; $global:pauses=@(); $global:mode='transient'
$lockMessage='Failed to initialize: unable to resolve docker endpoint: context desktop-linux: open C:\Users\Test User\.docker\contexts\meta\abc123\meta.json: The process cannot access the file because it is being used by another process.'
function Say([string]$message) {}
function Start-Sleep([int]$Seconds) { $global:pauses += $Seconds }
function docker {
    $global:attempts++
    if ($global:mode -eq 'transient' -and $global:attempts -eq 3) { $global:LASTEXITCODE=0; return 'Build completed' }
    if ($global:mode -eq 'success') { $global:LASTEXITCODE=0; return 'Build completed' }
    if ($global:mode -in @('transient','persistent')) { Write-Error $lockMessage -ErrorAction Continue }
    elseif ($global:mode -eq 'compile') { Write-Error 'ERROR: failed to solve: process RUN pip install did not complete successfully: exit code: 1' -ErrorAction Continue }
    elseif ($global:mode -eq 'permission') { Write-Error 'Failed to initialize: unable to resolve docker endpoint: context desktop-linux: open C:\Users\Test\.docker\contexts\meta\abc123\meta.json: Access is denied.' -ErrorAction Continue }
    elseif ($global:mode -eq 'other-file') { Write-Error 'Failed to initialize: unable to resolve docker endpoint: context desktop-linux: open C:\project\source.py: The process cannot access the file because it is being used by another process.' -ErrorAction Continue }
    $global:LASTEXITCODE=17
}
try {
    InvokeDockerBuild @('build','--platform','linux/amd64','.')
    if ($global:attempts -ne 3 -or ($global:pauses -join ',') -ne '2,2') { throw 'No reintento exactamente el bloqueo transitorio del contexto.' }
    if ($ErrorActionPreference -cne 'Stop') { throw 'No restauro la preferencia de errores.' }
    foreach ($case in @('persistent','compile','permission','other-file')) {
        $global:mode=$case; $global:attempts=0; $global:pauses=@(); $rejected=$false
        try { InvokeDockerBuild @('build','.') } catch { $rejected=$_.Exception.Message -match '17\.$' }
        $expected=if ($case -eq 'persistent') { 3 } else { 1 }
        if (-not $rejected -or $global:attempts -ne $expected -or $global:pauses.Count -ne ($expected-1)) { throw "Reintento o codigo incorrecto para $case." }
    }
    $global:mode='success'; $global:attempts=0; $global:pauses=@()
    InvokeDockerBuild @('build','.')
    if ($global:attempts -ne 1 -or $global:pauses.Count -ne 0) { throw 'Se repitio un build exitoso.' }
    $rejected=$false
    try { InvokeDockerBuild @('push','example/image') } catch { $rejected=$true }
    if (-not $rejected -or $global:attempts -ne 1) { throw 'El reintento debe limitarse a build.' }
    Write-Host 'OK: 7 escenarios de docker build retry; sin Docker ni nube.'
} finally {
    Remove-Item Function:\docker -ErrorAction SilentlyContinue
    Remove-Variable attempts,pauses,mode -Scope Global -ErrorAction SilentlyContinue
}
