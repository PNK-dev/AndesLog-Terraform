#requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$lab = Join-Path $PSScriptRoot '..\lab.ps1'
$tokens = $null; $errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($lab, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw 'No se pudo analizar lab.ps1.' }
foreach ($name in @('ResolveErpIngress', 'GetLegacyAlbIngress', 'ResolveErpBlobRole')) {
    $definition = @($ast.FindAll({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name }, $true))
    if ($definition.Count -ne 1) { throw "No se encontró $name." }
    Invoke-Expression $definition[0].Extent.Text
}

if ((ResolveErpIngress 'operator' '' '' '203.0.113.9/32') -ne '203.0.113.9/32') { throw 'No se restringió al operador.' }
if ((ResolveErpIngress 'public' '203.0.113.9/32' '' '') -ne '0.0.0.0/0') { throw 'No se seleccionó acceso público explícito.' }
if ((ResolveErpIngress 'preserve' '203.0.113.9/32' '0.0.0.0/0' '') -ne '203.0.113.9/32') { throw 'Un clon no conservó el CIDR remoto.' }
if ((ResolveErpIngress 'preserve' '' '203.0.113.8/32' '') -ne '203.0.113.8/32') { throw 'No se conservó el CIDR local sin estado.' }
if ((ResolveErpIngress 'preserve' '' '' '') -ne '0.0.0.0/0') { throw 'Cambió el valor compatible de un despliegue inicial.' }
$legacy = "resource example {`n    cidr_ipv4 = `"203.0.113.18/32`"`n}"
if ((GetLegacyAlbIngress $legacy) -ne '203.0.113.18/32') { throw 'No se conservó el CIDR del estado anterior.' }
foreach ($invalidLegacy in @('', 'cidr_ipv4 = null', "$legacy`ncidr_ipv4 = `"0.0.0.0/0`"")) {
    $blocked = $false
    try { $null = GetLegacyAlbIngress $invalidLegacy } catch { $blocked = $true }
    if (-not $blocked) { throw 'El CIDR anterior ambiguo debe detener Deploy.' }
}
foreach ($invalid in @('1.2.3.4/24', '999.2.3.4/32', '', 'bad/32')) {
    $blocked = $false
    try { $null = ResolveErpIngress 'operator' '' '' $invalid } catch { $blocked = $true }
    if (-not $blocked) { throw "No se rechazó el CIDR de operador inválido: $invalid" }
}
if (-not (ResolveErpBlobRole 'restricted' 'false' 'false')) { throw 'No se seleccionó el rol restringido.' }
if (ResolveErpBlobRole 'builtin' 'true' 'true') { throw 'No se seleccionó el rol integrado explícito.' }
if (-not (ResolveErpBlobRole 'preserve' 'true' 'false')) { throw 'Un clon no conservó el rol restringido remoto.' }
if (ResolveErpBlobRole 'preserve' 'false' 'true') { throw 'No se respetó el rol remoto existente.' }
if (-not (ResolveErpBlobRole 'preserve' '' '')) { throw 'Un primer despliegue debe seleccionar el rol restringido.' }
$blocked = $false
try { $null = ResolveErpBlobRole 'preserve' 'unknown' '' } catch { $blocked = $true }
if (-not $blocked) { throw 'Un rol desconocido debe detener Deploy.' }
Write-Host 'OK: exposición pública explícita, restricción al operador y preservación entre clones.'
