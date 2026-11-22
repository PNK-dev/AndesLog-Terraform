$ErrorActionPreference = 'Stop'
$lab = Join-Path (Split-Path -Parent $PSScriptRoot) 'lab.ps1'
$tokens = $null; $errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($lab, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw 'No se pudo analizar lab.ps1.' }
foreach ($name in @('InvokeTailscaleStage','TfOutputJson')) {
    $definition = @($ast.FindAll({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name }, $true))
    if ($definition.Count -ne 1) { throw "No se encontro $name." }
    Invoke-Expression $definition[0].Extent.Text
}
# The real JSON helper changes directory; Capture below prevents any CLI call.
$azureRoot = (Get-Item $PSScriptRoot).FullName; $awsRoot = (Get-Item (Split-Path -Parent $PSScriptRoot)).FullName
$azureOverlay = 'azure-overlay'; $awsOverlay = 'aws-overlay'
$global:events = New-Object System.Collections.ArrayList
$global:mode = 'ok'
$global:saved = @{}
$global:enrollArgs = @()
function Say($message) {}
function ReadJson($path) { if ($global:saved.ContainsKey($path)) { return $global:saved[$path].Clone() }; return @{ keep = 'value' } }
function SaveJson($path, $data) { $global:saved[$path] = $data.Clone(); [void]$global:events.Add("save:$path") }
function Native($exe, $arguments) {
    $event = if (($arguments -join ' ') -match 'test-tailscale-ha\.ps1') { 'probe' } else { 'enroll' }
    [void]$global:events.Add($event)
    if ($event -eq 'enroll') { $global:enrollArgs = @($arguments) }
    if (($global:mode -eq 'enroll-fail' -and $event -eq 'enroll') -or ($global:mode -eq 'probe-fail' -and $event -eq 'probe')) { throw 'Tailscale stage failed.' }
}
function Tf($root, $arguments) {
    if ($arguments -notcontains '-refresh=false') { throw 'La fase interna repite refresh aunque las fases completas ya lo ejecutaron.' }
    $label = if ($root -eq $azureRoot) { 'azure-root' } else { 'aws-root' }
    [void]$global:events.Add("apply:$label")
    if ($global:mode -eq 'azure-fail' -and $root -eq $azureRoot) { throw 'Azure failed.' }
}
function Capture($exe, $arguments) {
    if ($exe -ne 'terraform' -or $arguments[0] -ne 'output' -or $arguments[1] -ne '-json') { throw 'Se intento una llamada externa inesperada.' }
    $name = $arguments[2]
    if ($name -eq 'tailscale_router_ids') { return '["i-12345678","i-12345679"]' }
    if ($name -eq 'tailscale_router_names') { return '["azure-a","azure-b","azure-c"]' }
    if ($name -eq 'object_with_value') { return '{"value":"keep-original-object","enabled":true}' }
    if ($name -eq 'invalid_json') { return 'this is not json' }
    throw 'Output inesperado.'
}
function RunStage { InvokeTailscaleStage '10.20.11.4' 'router-azure' 'i-12345678' 'lab-rg' 'us-east-1' (Split-Path -Parent $lab) }
try {
    RunStage
    if (($global:events -join ',') -ne 'enroll,save:azure-overlay,save:aws-overlay,apply:azure-root,apply:aws-root') { throw 'Orden de fases incorrecto.' }
    if (-not $global:saved['aws-overlay'].enable_tailscale_files_test -or $global:saved['azure-overlay'].tailscale_files_private_ip -cne '10.20.11.4') { throw 'Preferencias Tailscale incorrectas.' }
    $global:events.Clear(); $global:mode = 'enroll-fail'
    try { RunStage; throw 'La fase no debio continuar.' } catch { if ($_.Exception.Message -eq 'La fase no debio continuar.') { throw } }
    if (($global:events -join ',') -ne 'enroll') { throw 'Una falla de registro no debe cambiar preferencias ni aplicar Terraform.' }
    $global:events.Clear(); $global:mode = 'azure-fail'
    try { RunStage; throw 'La fase no debio continuar.' } catch { if ($_.Exception.Message -eq 'La fase no debio continuar.') { throw } }
    if (($global:events -join ',') -match 'apply:aws-root') { throw 'Una falla de Azure debe detener la ruta AWS.' }
    $global:events.Clear(); $global:saved = @{}; $global:mode = 'probe-fail'
    try { InvokeTailscaleStage '10.20.11.4' 'azure-a' 'i-12345678' 'lab-rg' 'us-east-1' (Split-Path -Parent $lab) $true 'arn:aws:iam::123456789012:role/LabRole'; throw 'La fase no debio continuar.' }
    catch { if ($_.Exception.Message -eq 'La fase no debio continuar.') { throw } }
    if ($global:saved['aws-overlay'].ContainsKey('activate_tailscale_ha_routes')) { throw 'Una falla de SMB no debe activar rutas HA.' }
    $global:events.Clear(); $global:mode = 'ok'
    $global:saved['aws-overlay']['tailscale_ha_controller_enabled'] = $false
    InvokeTailscaleStage '10.20.11.4' 'azure-a' 'i-12345678' 'lab-rg' 'us-east-1' (Split-Path -Parent $lab) $true 'arn:aws:iam::123456789012:role/LabRole'
    if (-not $global:saved['aws-overlay'].activate_tailscale_ha_routes -or -not $global:saved['aws-overlay'].tailscale_ha_routers_verified) { throw 'Falta activar HA después de la prueba exitosa.' }
    if (-not $global:saved['aws-overlay'].tailscale_ha_controller_enabled) { throw 'La solicitud explicita HA debe reactivar el controlador despues de verificar los routers.' }
    $awsIndex = [Array]::IndexOf($global:enrollArgs, '-AdditionalAwsInstanceIds')
    $azureIndex = [Array]::IndexOf($global:enrollArgs, '-AdditionalAzureVmNames')
    if ($awsIndex -lt 0 -or $azureIndex -lt 0 -or $global:enrollArgs[$awsIndex+1] -cne 'i-12345679' -or $global:enrollArgs[$azureIndex+1] -cne 'azure-b,azure-c') { throw 'El JSON de 2/3 routers no llego como elementos individuales a enrollment.' }
    if (@($global:events | Where-Object { $_ -like 'apply:*' }).Count -ne 5) { throw 'La fase HA debe aplicar sus cinco pasos acotados.' }
    $global:saved['aws-overlay']['tailscale_ha_controller_enabled'] = $false
    $global:events.Clear()
    InvokeTailscaleStage '10.20.11.4' 'azure-a' 'i-12345678' 'lab-rg' 'us-east-1' (Split-Path -Parent $lab) $false ''
    if ($global:saved['aws-overlay'].tailscale_ha_controller_enabled) { throw 'Preservar HA existente sin solicitud explicita no debe reactivar un controlador pausado.' }
    $awsJson = TfOutputJson $awsRoot 'tailscale_router_ids'
    $azureJson = TfOutputJson $azureRoot 'tailscale_router_names'
    if ($awsJson -cne '["i-12345678","i-12345679"]' -or $azureJson -cne '["azure-a","azure-b","azure-c"]') { throw 'El helper agrego un envoltorio a los arrays JSON.' }
    $objectJson = TfOutputJson $awsRoot 'object_with_value'
    if ($objectJson -cne '{"value":"keep-original-object","enabled":true}') { throw 'Se trunco un objeto JSON que contiene una propiedad value.' }
    $invalidRejected = $false
    try { TfOutputJson $awsRoot 'invalid_json' | Out-Null } catch { $invalidRejected = $true }
    if (-not $invalidRejected) { throw 'Se acepto un output no JSON.' }
    Write-Output "Tailscale stage: ordering, HA probe, raw JSON 2/3 arrays and failure-stop scenarios passed on PowerShell $($PSVersionTable.PSVersion)."
} finally { Remove-Variable events, mode, saved, enrollArgs -Scope Global -ErrorAction SilentlyContinue }
