#requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$lab = Join-Path $PSScriptRoot '..\lab.ps1'
$tokens = $null; $errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($lab, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw 'No se pudo analizar lab.ps1.' }
foreach ($name in @('ResolveErpIngress', 'GetLegacyAlbIngress', 'ResolveErpBlobRole', 'SaveRecreateSecurityPreferences')) {
    $definition = @($ast.FindAll({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name }, $true))
    if ($definition.Count -ne 1) { throw "No se encontró $name." }
    Invoke-Expression $definition[0].Extent.Text
}
$repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$awsRoot = Join-Path $repo 'environments\lab\aws'
$azureRoot = Join-Path $repo 'environments\lab\azure'
$awsOverlay = 'aws-overlay'; $azureOverlay = 'azure-overlay'
$ErpExposure = 'preserve'; $ErpBlobRole = 'preserve'; $AdminPublicCidr = '203.0.113.1/32'
$global:ingress = '203.0.113.9/32'; $global:role = 'true'; $global:azureState = ''; $global:awsState = ''
$global:savedAws = @{}; $global:savedAzure = @{}
function TfOutput([string]$root, [string]$name) {
    if ($name -eq 'web_alb_ingress_cidr') { return $global:ingress }
    if ($name -eq 'erp_ingest_restricted_role_enabled') { return $global:role }
    throw 'Output inesperado.'
}
function ReadJson([string]$path) { if ($path -eq 'aws-overlay') { return $global:savedAws }; return $global:savedAzure }
function SaveJson([string]$path, $value) { if ($path -eq 'aws-overlay') { $global:savedAws = $value } else { $global:savedAzure = $value } }
function Capture([string]$exe, [string[]]$arguments) {
    if ($arguments[1] -eq 'show') { return "cidr_ipv4 = `"203.0.113.18/32`"" }
    if ((Get-Location).Path -eq $awsRoot) { return $global:awsState }
    return $global:azureState
}
try {
    SaveRecreateSecurityPreferences
    if ($global:savedAws['alb_ingress_cidr'] -ne '203.0.113.9/32' -or -not $global:savedAzure['erp_ingest_restricted_role_enabled']) {
        throw 'Recreate no conservó la restricción y el rol del estado remoto.'
    }
    $global:ingress = ''; $global:awsState = 'aws_vpc_security_group_ingress_rule.alb_http'
    SaveRecreateSecurityPreferences
    if ($global:savedAws['alb_ingress_cidr'] -ne '203.0.113.18/32') { throw 'No se leyó la regla de un estado antiguo.' }
    $global:role = ''; $global:azureState = 'azurerm_role_definition.erp_ingest_blob[0]'; $blocked = $false
    try { SaveRecreateSecurityPreferences } catch { $blocked = $true }
    if (-not $blocked) { throw 'No se bloqueó Recreate con un rol existente desconocido.' }
    Write-Host 'OK: Recreate conserva restricciones de ambos estados o se detiene antes de la baja.'
} finally {
    Remove-Variable ingress, role, azureState, awsState, savedAws, savedAzure -Scope Global -ErrorAction SilentlyContinue
}
