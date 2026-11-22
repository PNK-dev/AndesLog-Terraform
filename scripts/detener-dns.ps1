#requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$edge = Join-Path $repo 'environments\edge\azure'
if (-not $env:TF_CLOUD_ORGANIZATION) { $env:TF_CLOUD_ORGANIZATION = 'AndesLog' }

$subscription = (& az account show --query id -o tsv | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $subscription -notmatch '^[0-9a-fA-F-]{36}$') { throw 'No se pudo comprobar la suscripción Azure.' }
& terraform "-chdir=$edge" init -input=false -no-color
if ($LASTEXITCODE -ne 0) { throw 'No se pudo inicializar el estado DNS.' }
$raw = & terraform "-chdir=$edge" output -json
if ($LASTEXITCODE -ne 0) { throw 'No se pudo leer el estado DNS.' }
$outputs = ($raw | Out-String) | ConvertFrom-Json
if ($null -eq $outputs.PSObject.Properties['edge_settings']) {
    Write-Host '[AndesLog] El estado DNS está vacío; no se eliminó ningún perfil.'
    return
}
$settings = $outputs.edge_settings.value
if ($settings.subscription_id -cne $subscription -or $settings.recovery_mode) {
    throw 'La suscripción DNS no coincide o el perfil está en recuperación; no se elimina.'
}
$tempPath = [IO.Path]::GetTempPath()
$varsPath = Join-Path $tempPath ('andeslog-edge-' + [guid]::NewGuid().ToString('N') + '.json')
$planPath = Join-Path $tempPath ('andeslog-edge-' + [guid]::NewGuid().ToString('N') + '.tfplan')
try {
    [IO.File]::WriteAllText($varsPath, ($settings | ConvertTo-Json -Depth 10), (New-Object Text.UTF8Encoding $false))
    & terraform "-chdir=$edge" plan -destroy -input=false -no-color -lock-timeout=5m "-var-file=$varsPath" "-out=$planPath"
    if ($LASTEXITCODE -ne 0) { throw 'Falló el plan de baja DNS.' }
    $rawPlan = & terraform "-chdir=$edge" show -json $planPath
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo comprobar el plan de baja DNS.' }
    $plan = ($rawPlan | Out-String) | ConvertFrom-Json
    $allowed = @('azurerm_resource_group.edge', 'azurerm_traffic_manager_profile.erp', 'azurerm_traffic_manager_external_endpoint.primary')
    foreach ($change in @($plan.resource_changes)) {
        if (-not $change -or $change.mode -ne 'managed') { continue }
        $actions = @($change.change.actions)
        if ($actions.Count -eq 1 -and $actions[0] -ceq 'no-op') { continue }
        if ($change.address -cnotin $allowed -or $actions.Count -ne 1 -or $actions[0] -cne 'delete') {
            throw "El plan DNS contiene una acción inesperada en $($change.address); no se aplica."
        }
    }
    & terraform "-chdir=$edge" apply -input=false -no-color -lock-timeout=5m $planPath
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo completar la baja DNS.' }
    Write-Host '[AndesLog] Perfil Traffic Manager eliminado. El CNAME externo queda apuntando a un nombre liberado: pide al propietario desactivarlo o supervisarlo.'
} finally {
    if ([IO.File]::Exists($varsPath)) { [IO.File]::Delete($varsPath) }
    if ([IO.File]::Exists($planPath)) { [IO.File]::Delete($planPath) }
}
