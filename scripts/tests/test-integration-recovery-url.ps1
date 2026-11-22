#requires -Version 5.1
$ErrorActionPreference = 'Stop'
$path = Join-Path (Split-Path -Parent $PSScriptRoot) 'test-azure-integration-recovery.ps1'
$tokens = $null; $errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw 'No se pudo analizar la prueba de recuperación.' }
$function = @($ast.FindAll({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'AssertErpPublicUrl' }, $true))
if ($function.Count -ne 1) { throw 'Falta el validador de URL.' }
Invoke-Expression $function[0].Extent.Text
AssertErpPublicUrl 'https://andeslog-erp.wimiline.com' 'andeslog-erp.wimiline.com' $true
AssertErpPublicUrl 'https://d123.cloudfront.net' '' $false
AssertErpPublicUrl 'http://example.us-east-1.elb.amazonaws.com' '' $false
foreach ($url in @('http://andeslog-erp.wimiline.com', 'https://andeslog-erp.wimiline.com.attacker.test', 'https://andeslog-erp.wimiline.com:444', 'https://andeslog-erp.wimiline.com/path')) {
    $blocked=$false
    try { AssertErpPublicUrl $url 'andeslog-erp.wimiline.com' $true } catch { $blocked=$true }
    if (-not $blocked) { throw "La URL no autorizada fue aceptada: $url" }
}
$blocked=$false
try { AssertErpPublicUrl 'https://andeslog-erp.wimiline.com' 'andeslog-erp.wimiline.com' $false } catch { $blocked=$true }
if (-not $blocked) { throw 'El dominio externo no debe aceptarse sin HTTPS habilitado.' }
Write-Output 'Integration recovery URL: external ACM and rejected variants passed.'
