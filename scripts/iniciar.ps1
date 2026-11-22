#requires -Version 5.1
param([string]$NotificationEmail = '', [string]$SettingsFile = '', [string]$ErpDnsName = '', [string]$ErpRoute53ZoneId = '', [string]$TlsSettingsFile = '', [switch]$ExternalDns, [switch]$AdoptRetainedAzureData, [switch]$AdoptRetainedOptionalAzureData, [string]$RdsSnapshot = '', [string]$TrafficManagerName = '', [switch]$ResumeUninitializedBootstrap)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'entrypoint-settings.ps1')
. (Join-Path $PSScriptRoot 'dns-bootstrap.ps1')
$settingsPath = if ($SettingsFile) { [IO.Path]::GetFullPath($SettingsFile) } else { Join-Path (Split-Path -Parent $PSScriptRoot) '.lab-runtime\operator-settings.json' }
# Prefer the user's already working session. Try the standard Academy profile
# only when no profile was selected and the default session is not usable.
Select-AndeslogAwsSession
$email = Resolve-AndeslogNotificationEmail $NotificationEmail $env:TF_VAR_notification_email $settingsPath { Read-Host 'Correo para las alertas AWS y Azure' }
Save-AndeslogNotificationEmail $settingsPath $email
$env:TF_VAR_notification_email = $email
$tlsPath = if ($TlsSettingsFile) { [IO.Path]::GetFullPath($TlsSettingsFile) } else { Join-Path (Split-Path -Parent $PSScriptRoot) '.lab-runtime\erp-https-settings.json' }
if (Test-Path -LiteralPath $tlsPath) {
    try { $savedTls = Get-Content -LiteralPath $tlsPath -Raw | ConvertFrom-Json -ErrorAction Stop }
    catch { throw 'No se pudo leer la configuración local de HTTPS.' }
    if (-not $ErpDnsName -and $savedTls.PSObject.Properties.Name -contains 'hostname') { $ErpDnsName = [string]$savedTls.hostname }
    if (-not $ErpRoute53ZoneId -and $savedTls.PSObject.Properties.Name -contains 'zone_id') { $ErpRoute53ZoneId = [string]$savedTls.zone_id }
    if (-not $ErpRoute53ZoneId -and $savedTls.PSObject.Properties.Name -contains 'mode' -and $savedTls.mode -eq 'external') { $ExternalDns = $true }
    if (-not $TrafficManagerName -and $savedTls.PSObject.Properties.Name -contains 'traffic_manager_name') { $TrafficManagerName = [string]$savedTls.traffic_manager_name }
}
if (-not $ErpDnsName) { $ErpDnsName = Read-Host 'Nombre del ERP (por ejemplo erp.tudominio.com)' }
$ErpDnsName = $ErpDnsName.Trim().ToLowerInvariant()
if ($ExternalDns) {
    if ($ErpRoute53ZoneId) { throw 'Elige DNS externo o Route 53, no ambos.' }
    if ($ErpDnsName -cnotmatch '^(?=.{1,253}$)[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$' -or @($ErpDnsName.Split('.') | Where-Object { $_.Length -gt 63 }).Count -gt 0) { throw 'El nombre DNS externo no es válido.' }
    $overlayPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'environments\lab\aws\99-runtime.auto.tfvars.json'
    $overlay = @{}
    if (Test-Path -LiteralPath $overlayPath) {
        $existing = Get-Content -LiteralPath $overlayPath -Raw | ConvertFrom-Json -ErrorAction Stop
        foreach ($property in $existing.PSObject.Properties) { $overlay[$property.Name] = $property.Value }
    }
    $overlay['external_erp_certificate_domain'] = $ErpDnsName
    $overlay['external_erp_https_enabled'] = $true
    # Recover the persistent DNS configuration even in a fresh clone. The
    # workspace is independent of both disposable lab states.
    if (-not $env:TF_CLOUD_ORGANIZATION) { $env:TF_CLOUD_ORGANIZATION = 'AndesLog' }
    $edgeRoot = Join-Path (Split-Path -Parent $PSScriptRoot) 'environments\edge\azure'
    & terraform "-chdir=$edgeRoot" init -input=false -no-color
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo inicializar el estado DNS persistente.' }
    # Windows PowerShell 5 promotes native stderr records to terminating
    # errors under Stop, preventing detection of an intentionally empty HCP
    # workspace. Capture the CLI result with Continue, then restore Stop.
    $previousPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $dnsOutput = & terraform "-chdir=$edgeRoot" output -json 2>&1
        $dnsExitCode = $LASTEXITCODE
    } finally { $ErrorActionPreference = $previousPreference }
    $dnsValues = $null
    if ($dnsExitCode -ne 0) {
        $dnsDiagnostic = (@($dnsOutput | ForEach-Object { if ($null -ne $_) { $_.ToString() } }) -join "`n")
        if ($dnsDiagnostic -notmatch '(?i)could not read state version outputs:\s*resource not found') {
            throw 'No se pudo leer el estado DNS persistente.'
        }
        Write-Host '[AndesLog] El workspace DNS esta vacio; se recuperara el nombre Traffic Manager desde el CNAME existente.'
    } else {
        try { $dnsValues = ($dnsOutput | Out-String) | ConvertFrom-Json -ErrorAction Stop }
        catch { throw 'El estado DNS persistente no devolvio JSON valido.' }
    }
    $dnsSettings = if ($null -ne $dnsValues -and $null -ne $dnsValues.PSObject.Properties['edge_settings']) { $dnsValues.edge_settings.value } else { $null }
    if ($dnsSettings) {
        $subscription = (& az account show --query id -o tsv | Out-String).Trim()
        if ($LASTEXITCODE -ne 0) { throw 'No se pudo comprobar la suscripción Azure.' }
        $resolvedDns = Resolve-AndeslogStableDns $dnsSettings $ErpDnsName $subscription
        if ($TrafficManagerName -and $TrafficManagerName -cne $resolvedDns.profile) { throw 'El nombre Traffic Manager no coincide con el estado DNS.' }
        $TrafficManagerName = $resolvedDns.profile
    } else {
        # The previous total teardown removed the DNS profile. Recover its
        # desired name from the owner's existing CNAME, without changing DNS.
        $records = @(Resolve-DnsName -Name $ErpDnsName -Type CNAME -ErrorAction Stop)
        $TrafficManagerName = Resolve-AndeslogTrafficManagerName $ErpDnsName $TrafficManagerName $records
        $available = (& az network traffic-manager profile check-dns --name $TrafficManagerName --query nameAvailable -o tsv | Out-String).Trim()
        if ($LASTEXITCODE -ne 0 -or $available -ine 'true') {
            throw 'El nombre Traffic Manager no está disponible o no pudo comprobarse. No inicies el ERP hasta revisar la propiedad del DNS.'
        }
    }
    $overlay['enable_traffic_manager_probe'] = $true
    $overlay['traffic_manager_probe_hostname'] = $ErpDnsName
    $env:ANDESLOG_TRAFFIC_MANAGER_NAME = $TrafficManagerName
    [IO.File]::WriteAllText($overlayPath, ($overlay | ConvertTo-Json -Depth 30), (New-Object System.Text.UTF8Encoding $false))
    $tlsJson = @{ hostname = $ErpDnsName; mode = 'external'; traffic_manager_name = $TrafficManagerName } | ConvertTo-Json -Compress
} else {
    if (-not $ErpRoute53ZoneId) { $ErpRoute53ZoneId = Read-Host 'ID de la zona pública Route 53 delegada' }
    $ErpRoute53ZoneId = $ErpRoute53ZoneId.Trim().ToUpperInvariant()
    . (Join-Path $PSScriptRoot 'erp-tls-guard.ps1')
    $null = Resolve-AndeslogManagedTls $true 'false' '' '' $ErpDnsName $ErpRoute53ZoneId ''
    $tlsJson = @{ hostname = $ErpDnsName; zone_id = $ErpRoute53ZoneId; mode = 'route53' } | ConvertTo-Json -Compress
}
$tlsDirectory = Split-Path -Parent $tlsPath
if (-not (Test-Path -LiteralPath $tlsDirectory)) { New-Item -ItemType Directory -Path $tlsDirectory -Force | Out-Null }
[IO.File]::WriteAllText($tlsPath, $tlsJson, (New-Object System.Text.UTF8Encoding $false))
Write-Host '[AndesLog] Iniciando AWS, Azure, ERP con HTTPS ACM y la prueba privada Tailscale. El proceso puede tardar.'
Write-Host '[AndesLog] Si hay routers nuevos, sigue las instrucciones de autorizacion en el navegador.'
$deployArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $PSScriptRoot 'lab.ps1'), '-Action', 'Deploy', '-EnableRemoteAccess', '-SkipIntercloudVpn', '-DisableInstanceRefresh', '-EnableTailscale', '-EnableTailscaleHa', '-EnableRdsRegionalBackups', '-ErpExposure', 'operator')
if (-not $ExternalDns) { $deployArgs += @('-EnableManagedErpTls', '-ErpDnsName', $ErpDnsName, '-ErpRoute53ZoneId', $ErpRoute53ZoneId) }
if ($AdoptRetainedAzureData) { $deployArgs += '-AdoptRetainedAzureData' }
if ($AdoptRetainedOptionalAzureData) { $deployArgs += '-AdoptRetainedOptionalAzureData' }
if ($RdsSnapshot) { $deployArgs += @('-RdsSnapshot', $RdsSnapshot) }
if ($ResumeUninitializedBootstrap) { $deployArgs += '-ResumeUninitializedBootstrap' }
& powershell @deployArgs
if ($LASTEXITCODE -ne 0) { throw "El despliegue se detuvo con codigo $LASTEXITCODE. Revisa el mensaje y reintenta este mismo comando." }
