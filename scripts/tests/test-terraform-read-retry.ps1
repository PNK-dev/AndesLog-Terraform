#requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$tokens=$null; $errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot '..\lab.ps1'),[ref]$tokens,[ref]$errors)
if ($errors.Count) { throw 'Sintaxis invalida en lab.ps1.' }
foreach ($name in @('Capture','TfOutput')) {
    $node=$ast.Find({param($item) $item -is [Management.Automation.Language.FunctionDefinitionAst] -and $item.Name -eq $name},$true)
    . ([scriptblock]::Create($node.Extent.Text))
}
$global:attempts=0; $global:pauses=@(); $global:mode='discovery'; $global:succeedAt=3
function Start-Sleep([int]$Seconds) { $global:pauses += $Seconds }
function Invoke-FakeRead {
    $global:attempts++
    if ($global:attempts -eq $global:succeedAt) { $global:LASTEXITCODE=0; return 'value-from-state' }
    $message=switch ($global:mode) {
        'discovery' { 'Unsupported Terraform Enterprise version. The cloud option is not supported with this version of Terraform Enterprise.' }
        'gateway' { 'unexpected HTTP status code: 503' }
        'auth' { 'Error: unauthorized - status code: 401' }
        'missing' { 'Error: Output "test" not found' }
        'other' { 'Error: Invalid value for variable' }
    }
    Write-Error $message -ErrorAction Continue
    $global:LASTEXITCODE=7
}
function terraform { Invoke-FakeRead }
function aws { Invoke-FakeRead }
function Reset-Test([string]$Mode,[int]$SucceedAt=3) { $global:mode=$Mode; $global:succeedAt=$SucceedAt; $global:attempts=0; $global:pauses=@() }
function Assert-Attempts([int]$Count) {
    if ($global:attempts -ne $Count -or $global:pauses.Count -ne ($Count-1) -or @($global:pauses | Where-Object { $_ -ne 2 }).Count) { throw 'Numero de intentos o espera incorrectos.' }
    if ($ErrorActionPreference -cne 'Stop') { throw 'Se cambio la preferencia de errores.' }
}
foreach ($command in @(@('output','-raw','test'),@('state','list'),@('state','show','aws_instance.test'))) {
    Reset-Test 'discovery'
    if ((Capture 'terraform' $command) -cne 'value-from-state') { throw 'No devolvio la lectura recuperada.' }
    Assert-Attempts 3
}
Reset-Test 'gateway'
$null=Capture 'terraform' @('output','-json','test')
Assert-Attempts 3
foreach ($case in @('auth','other','discovery','gateway')) {
    Reset-Test $case 99
    $failed=$false
    try { Capture 'terraform' @('state','list') | Out-Null } catch { $failed=$_.Exception.Message -match '7\.' }
    if (-not $failed) { throw "Fallo persistente oculto: $case" }
    Assert-Attempts $(if ($case -in @('auth','other')) { 1 } else { 3 })
}
foreach ($writeCommand in @(@('apply'),@('destroy'),@('state','rm','aws_instance.test'))) {
    Reset-Test 'gateway'
    try { Capture 'terraform' $writeCommand | Out-Null } catch { }
    Assert-Attempts 1
}
Reset-Test 'gateway'
try { Capture 'aws' @('output') | Out-Null } catch { }
Assert-Attempts 1
Reset-Test 'discovery'
if ((TfOutput $PSScriptRoot 'test') -cne 'value-from-state') { throw 'TfOutput no reintento discovery.' }
Assert-Attempts 3
Reset-Test 'missing' 99
if ((TfOutput $PSScriptRoot 'test') -cne '') { throw 'No se admitio un output inexistente.' }
Assert-Attempts 1
foreach ($case in @('auth','discovery')) {
    Reset-Test $case 99
    $failed=$false
    try { TfOutput $PSScriptRoot 'test' | Out-Null } catch { $failed=$true }
    if (-not $failed) { throw 'TfOutput oculto un error de autenticacion o discovery como output vacio.' }
    Assert-Attempts $(if ($case -eq 'auth') { 1 } else { 3 })
}
Write-Host 'OK: 16 escenarios de lecturas Terraform; sin CLI real, mutaciones ni esperas.'
