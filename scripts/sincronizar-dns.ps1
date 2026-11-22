#requires -Version 5.1
param(
    [string]$TrafficManagerName = '',
    [string]$ErpHostname = '',
    [switch]$PlanOnly
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'dns-plan-guard.ps1')
$repo = Split-Path -Parent $PSScriptRoot
$edgeRoot = Join-Path $repo 'environments\edge\azure'
$awsRoot = Join-Path $repo 'environments\lab\aws'
if (-not $env:TF_CLOUD_ORGANIZATION) { $env:TF_CLOUD_ORGANIZATION = 'AndesLog' }

$subscription = (& az account show --query id --output tsv | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $subscription -notmatch '^[0-9a-fA-F-]{36}$') { throw 'Inicia sesión en la suscripción Azure correcta.' }
$requestedTrafficManagerName = $TrafficManagerName
$primary = (& terraform "-chdir=$awsRoot" output -raw alb_dns_name | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $primary -notmatch '^[a-z0-9-]+\.[a-z0-9-]+\.elb\.amazonaws\.com$') {
    throw 'No se pudo obtener el DNS del ALB desde el estado AWS.'
}

& terraform "-chdir=$edgeRoot" init -input=false -no-color
if ($LASTEXITCODE -ne 0) { throw 'No se pudo inicializar el estado persistente DNS.' }
$previousPreference = $ErrorActionPreference
try {
    $ErrorActionPreference = 'Continue'
    $rawOutput = & terraform "-chdir=$edgeRoot" output -json 2>&1
    $outputExitCode = $LASTEXITCODE
} finally { $ErrorActionPreference = $previousPreference }
$outputs = $null
if ($outputExitCode -eq 0) {
    $outputs = ($rawOutput | Out-String) | ConvertFrom-Json
} else {
    $diagnostic = (@($rawOutput | ForEach-Object { if ($null -ne $_) { $_.ToString() } }) -join "`n")
    if ($diagnostic -notmatch '(?i)could not read state version outputs:\s*resource not found') {
        throw 'No se pudieron leer los outputs del estado DNS.'
    }
    if (-not $TrafficManagerName -or -not $ErpHostname) {
        throw 'El estado DNS está vacío; para crear la entrada inicial indica -TrafficManagerName y -ErpHostname.'
    }
    $previousPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $existingGroup = & az group show --name andeslog-edge-rg --query id --output tsv 2>&1
        $groupExitCode = $LASTEXITCODE
    } finally { $ErrorActionPreference = $previousPreference }
    if ($groupExitCode -eq 0 -and ($existingGroup | Out-String).Trim()) {
        throw 'El estado DNS está vacío pero andeslog-edge-rg ya existe; revisa/importa ese grupo antes de aplicar.'
    }
    $previousPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $nameAvailableOutput = & az network traffic-manager profile check-dns --name $TrafficManagerName --query nameAvailable --output tsv 2>&1
        $nameAvailableExitCode = $LASTEXITCODE
    } finally { $ErrorActionPreference = $previousPreference }
    $nameAvailable = ($nameAvailableOutput | Out-String).Trim()
    if ($nameAvailableExitCode -ne 0 -or $nameAvailable -ine 'true') {
        throw 'El estado DNS está vacío y el nombre Traffic Manager no está disponible; no se creará un perfil duplicado.'
    }
    Write-Host '[AndesLog] El estado DNS está vacío y el nombre sigue libre; se creará la entrada persistente inicial.'
    $outputs = [PSCustomObject]@{}
}
if (($null -ne $outputs.PSObject.Properties['active_region_mode']) -and $outputs.active_region_mode.value -cne 'primary') {
    throw 'El DNS está en modo recuperación; una sincronización automática podría reactivar el primario antiguo.'
}
$settings = if ($null -ne $outputs.PSObject.Properties['edge_settings']) { $outputs.edge_settings.value } else { $null }
if ($settings) {
    if ($settings.subscription_id -cne $subscription) { throw 'La suscripción actual no coincide con el estado DNS.' }
    if ($settings.recovery_mode) { throw 'El DNS está en modo recuperación; una sincronización automática podría reactivar el primario antiguo.' }
    if ($ErpHostname -and $ErpHostname -cne $settings.erp_hostname) { throw 'El dominio no coincide con el estado existente.' }
    if ($requestedTrafficManagerName -and $requestedTrafficManagerName -cne $settings.traffic_manager_name) {
        $previousPreference = $ErrorActionPreference
        try {
            $ErrorActionPreference = 'Continue'
            $stateAddresses = & terraform "-chdir=$edgeRoot" state list 2>&1
            $stateExitCode = $LASTEXITCODE
        } finally { $ErrorActionPreference = $previousPreference }
        if ($stateExitCode -ne 0) { throw 'No se pudo comprobar el estado DNS antes de cambiar el nombre del perfil.' }
        $trackedAddresses = @($stateAddresses | ForEach-Object { $_.ToString().Trim() } | Where-Object { $_ })
        if ($trackedAddresses -contains 'azurerm_traffic_manager_profile.erp' -or
            @($trackedAddresses | Where-Object { $_ -cne 'azurerm_resource_group.edge' }).Count -gt 0) {
            throw 'El nombre no coincide con el perfil DNS administrado; no se reemplazará un perfil existente.'
        }
        $previousPreference = $ErrorActionPreference
        try {
            $ErrorActionPreference = 'Continue'
            $nameAvailableOutput = & az network traffic-manager profile check-dns --name $requestedTrafficManagerName --query nameAvailable --output tsv 2>&1
            $nameAvailableExitCode = $LASTEXITCODE
        } finally { $ErrorActionPreference = $previousPreference }
        if ($nameAvailableExitCode -ne 0 -or ($nameAvailableOutput | Out-String).Trim() -ine 'true') {
            throw 'El perfil parcial no está creado y el nombre Traffic Manager solicitado no está disponible.'
        }
        Write-Host '[AndesLog] El estado parcial solo contiene el grupo de recursos; se usará el nuevo nombre disponible para crear el perfil.'
        $TrafficManagerName = $requestedTrafficManagerName
    } else {
        $TrafficManagerName = [string]$settings.traffic_manager_name
    }
    $ErpHostname = [string]$settings.erp_hostname
} elseif ($null -ne $outputs.PSObject.Properties['external_cname']) {
    $record = $outputs.external_cname.value
    if ($record.target -notmatch '^([a-z0-9-]+)\.trafficmanager\.net\.?$') { throw 'El destino DNS guardado es inesperado.' }
    if ($TrafficManagerName -and $TrafficManagerName -cne $Matches[1]) { throw 'El nombre no coincide con el estado DNS.' }
    $TrafficManagerName = $Matches[1]
    if ($ErpHostname -and $ErpHostname -cne $record.name) { throw 'El dominio no coincide con el estado DNS.' }
    $ErpHostname = [string]$record.name
    $profile = & az network traffic-manager profile show -g andeslog-edge-rg -n $TrafficManagerName --query id -o tsv 2>$null
    if ($LASTEXITCODE -ne 0 -or (($profile | Out-String).Trim()) -notmatch "^/subscriptions/$subscription/") {
        throw 'No se pudo confirmar el perfil DNS existente en la suscripción actual.'
    }
}
if (-not $TrafficManagerName -or -not $ErpHostname) {
    throw 'Para crear la entrada inicial indica -TrafficManagerName y -ErpHostname.'
}

$tfvars = @(
    "-var=subscription_id=$subscription",
    "-var=traffic_manager_name=$TrafficManagerName",
    "-var=erp_hostname=$ErpHostname",
    "-var=primary_alb_hostname=$primary"
)
if ($settings) {
    $tfvars += "-var=resource_group_name=$($settings.resource_group_name)"
    $tfvars += "-var=resource_group_location=$($settings.resource_group_location)"
    $tfvars += "-var=recovery_alb_hostname=$($settings.recovery_alb_hostname)"
}
$planPath = Join-Path ([IO.Path]::GetTempPath()) ("andeslog-dns-{0}.tfplan" -f [guid]::NewGuid().ToString('N'))
try {
    & terraform "-chdir=$edgeRoot" plan -input=false -no-color "-out=$planPath" @tfvars
    if ($LASTEXITCODE -ne 0) { throw 'El plan DNS falló; no se aplicaron cambios.' }
    $planJson = & terraform "-chdir=$edgeRoot" show -json $planPath
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo revisar el plan DNS.' }
    $plan = ($planJson | Out-String) | ConvertFrom-Json
    Assert-AndeslogDnsPlan $plan
    if ($PlanOnly) { return }
    & terraform "-chdir=$edgeRoot" apply -input=false -no-color $planPath
    if ($LASTEXITCODE -ne 0) { throw 'La sincronización DNS falló; revisa el estado antes de reintentar.' }
    Write-Host "[AndesLog] DNS estable: $TrafficManagerName.trafficmanager.net"
    Write-Host '[AndesLog] Comprueba la salud de Traffic Manager antes de cambiar el CNAME externo.'
} finally {
    if ([IO.File]::Exists($planPath)) { [IO.File]::Delete($planPath) }
}
