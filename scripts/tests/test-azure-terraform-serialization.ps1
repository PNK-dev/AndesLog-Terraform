#requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$lab = Join-Path $PSScriptRoot '..\lab.ps1'
$tokens = $null; $errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($lab, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw 'No se pudo analizar lab.ps1.' }
$definition = @($ast.FindAll({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Tf' }, $true))
if ($definition.Count -ne 1) { throw 'No se encontró Tf.' }
Invoke-Expression $definition[0].Extent.Text
$repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$azureRoot = Join-Path $repo 'environments\lab\azure'
$awsRoot = Join-Path $repo 'environments\lab\aws'
$awsOverlay = 'unused'
$global:observedArguments = @()
function Native([string]$exe, [string[]]$arguments) { $global:observedArguments = @($arguments) }
function ReadJson([string]$path) { return @{} }

foreach ($operation in @('plan', 'apply', 'destroy')) {
    Tf $azureRoot @($operation, '-input=false', '-no-color')
    if (($global:observedArguments -join ' ') -ne "$operation -parallelism=1 -input=false -no-color") {
        throw "La operación Azure $operation no se serializó."
    }
    Tf $awsRoot @($operation, '-input=false', '-no-color')
    if (($global:observedArguments -join ' ') -ne "$operation -input=false -no-color") {
        throw "Se alteró la operación AWS $operation."
    }
}
Tf $azureRoot @('output', '-raw', 'example')
if (($global:observedArguments -join ' ') -ne 'output -raw example') { throw 'Se alteró un comando Azure de lectura.' }
Write-Host 'OK: plan/apply/destroy Azure serializados; AWS y los comandos de lectura no cambian.'
