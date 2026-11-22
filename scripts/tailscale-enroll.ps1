#requires -Version 5.1
param(
    [Parameter(Mandatory = $true)][string]$AwsInstanceId,
    [Parameter(Mandatory = $true)][string]$AzureVmName,
    [Parameter(Mandatory = $true)][string]$AzureResourceGroup,
    [Parameter(Mandatory = $true)][string]$FilesIp,
    [string]$AwsRegion = 'us-east-1',
    [string]$AdditionalAwsInstanceIds = '',
    [string]$AdditionalAzureVmNames = '',
    [switch]$HighAvailability,
    [string]$AddressFile = ''
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'tailscale-addresses.ps1')
if (-not $AddressFile) {
    $AddressFile = if ($env:ANDESLOG_TAILSCALE_IP_FILE) { $env:ANDESLOG_TAILSCALE_IP_FILE } else { Join-Path (Split-Path -Parent $PSScriptRoot) '.lab-runtime\tailscale-addresses.json' }
}
$AddressFile = [IO.Path]::GetFullPath($AddressFile)
$expectedAddresses = Read-AndeslogTailscaleAddresses $AddressFile
if ($AwsInstanceId -notmatch '^i-[0-9a-f]{8,17}$' -or $AzureVmName -notmatch '^[A-Za-z0-9-]{1,64}$' -or
    $AzureResourceGroup -notmatch '^[A-Za-z0-9._()-]{1,90}$' -or $AwsRegion -notmatch '^[a-z]{2}-[a-z]+-[0-9]+$') {
    throw 'Identificadores de los routers no validos.'
}
$parsedIp = $null
if (-not [Net.IPAddress]::TryParse($FilesIp, [ref]$parsedIp) -or
    $parsedIp.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork -or -not $FilesIp.StartsWith('10.20.11.')) {
    throw 'IP de Azure Files inesperada.'
}
$azureRoute = "$FilesIp/32"
$awsRoute = if ($HighAvailability) { '10.10.11.0/24,10.10.12.0/24' } else { '10.10.11.0/24' }
$awsIds = @($AwsInstanceId) + @($AdditionalAwsInstanceIds.Split(',') | Where-Object { $_ })
$azureNames = @($AzureVmName) + @($AdditionalAzureVmNames.Split(',') | Where-Object { $_ })
if (@($awsIds | Sort-Object -Unique).Count -ne $awsIds.Count -or @($azureNames | Sort-Object -Unique).Count -ne $azureNames.Count) {
    throw 'Los identificadores de routers deben ser distintos.'
}
if ($awsIds.Count -gt 2 -or $azureNames.Count -gt 3 -or ($HighAvailability -and ($awsIds.Count -ne 2 -or $azureNames.Count -ne 3))) {
    throw 'La preparación HA requiere exactamente dos routers AWS y tres Azure.'
}
foreach ($id in $awsIds) { if ($id -notmatch '^i-[0-9a-f]{8,17}$') { throw 'Identificador AWS inesperado.' } }
foreach ($name in $azureNames) { if ($name -notmatch '^[A-Za-z0-9-]{1,64}$') { throw 'Nombre de VM Azure inesperado.' } }
$encoding = New-Object System.Text.UTF8Encoding($false)

function Invoke-AwsRouter([string]$command, [string]$instanceId) {
    $tempFile = [IO.Path]::GetTempFileName()
    try {
        [IO.File]::WriteAllText($tempFile, (@{ commands = @($command) } | ConvertTo-Json -Compress), $encoding)
        $id = (& aws ssm send-command --region $AwsRegion --document-name AWS-RunShellScript --instance-ids $instanceId --parameters "file://$tempFile" --query Command.CommandId --output text).Trim()
        if ($LASTEXITCODE -ne 0 -or $id -notmatch '^[0-9a-f-]{36}$') { throw 'No se pudo ejecutar el comando SSM.' }
        for ($i = 0; $i -lt 90; $i++) {
            Start-Sleep -Seconds 2
            $response = & aws ssm get-command-invocation --region $AwsRegion --command-id $id --instance-id $instanceId --output json
            if ($LASTEXITCODE -ne 0) { throw 'No se pudo consultar el comando SSM.' }
            $result = $response | ConvertFrom-Json
            if ($result.Status -eq 'Success') { return "$($result.StandardOutputContent)`n$($result.StandardErrorContent)" }
            if ($result.Status -in @('Failed','Cancelled','TimedOut','Undeliverable','Terminated')) {
                throw "El router AWS devolvio $($result.Status): $($result.StandardErrorContent)"
            }
        }
        throw 'El router AWS no respondio dentro del tiempo esperado.'
    } finally { Remove-Item -LiteralPath $tempFile -Force -ErrorAction SilentlyContinue }
}

function Invoke-AzureRouter([string]$command, [string]$vmName) {
    # az.cmd on Windows can truncate a multiline argument at the first newline.
    # Azure CLI supports @file; the temporary script contains no credentials.
    $tempFile = [IO.Path]::GetTempFileName()
    try {
        [IO.File]::WriteAllText($tempFile, $command.Replace("`r`n", "`n"), $encoding)
        $raw = & az vm run-command invoke --resource-group $AzureResourceGroup --name $vmName --command-id RunShellScript --scripts "@$tempFile" --output json
        if ($LASTEXITCODE -ne 0) { throw 'No se pudo ejecutar el comando en la VM Azure.' }
        $result = $raw | ConvertFrom-Json
        return (@($result.value | ForEach-Object { $_.message }) -join "`n")
    } finally { Remove-Item -LiteralPath $tempFile -Force -ErrorAction SilentlyContinue }
}

function New-EnrollmentCommand([string]$route) {
    return @'
set -eu
# Bound this wait below the SSM polling window. An unbounded cloud-init wait
# previously left Azure Run Command locked for up to 90 minutes on DNS failure.
if ! timeout 150s cloud-init status --wait >/dev/null; then
  # cloud-init retains its historical error even after a successful manual
  # retry. Accept only an installed client with its daemon actually running.
  if ! command -v tailscale >/dev/null || ! systemctl is-active --quiet tailscaled; then
    echo 'ANDESLOG_INIT_NOT_READY: Tailscale no esta instalado y activo tras cloud-init.' >&2
    exit 1
  fi
fi
if tailscale status --json 2>/dev/null | python3 -c 'import json,sys; sys.exit(0 if json.load(sys.stdin).get("BackendState") == "Running" else 1)' 2>/dev/null; then
  tailscale set --advertise-routes=__ROUTE__ --accept-routes=true --snat-subnet-routes=false
  echo ANDESLOG_AUTHENTICATED
else
  tailscale up --advertise-routes=__ROUTE__ --accept-routes --snat-subnet-routes=false --timeout=15s 2>&1 || true
fi
'@.Replace('__ROUTE__', $route)
}

function New-AwsBootstrapRecoveryCommand {
    $scriptPath = Join-Path $PSScriptRoot 'tailscale-router-cloud-init.sh'
    $encoded = [Convert]::ToBase64String([IO.File]::ReadAllBytes($scriptPath))
    return @'
set -eu
if timeout 150s cloud-init status --wait >/dev/null 2>&1 && command -v tailscale >/dev/null 2>&1 && systemctl is-active --quiet tailscaled; then
  echo ANDESLOG_TAILSCALE_SETUP_READY
  exit 0
fi
if command -v tailscale >/dev/null 2>&1 && systemctl is-active --quiet tailscaled; then
  echo ANDESLOG_TAILSCALE_SETUP_READY
  exit 0
fi
if echo __SCRIPT__ | base64 -d | bash >/var/log/andeslog-tailscale-bootstrap.log 2>&1; then
  :
else
  install_status=$?
  echo ANDESLOG_TAILSCALE_BOOTSTRAP_FAILED:$install_status >&2
  exit "$install_status"
fi
command -v tailscale >/dev/null
systemctl is-active --quiet tailscaled
echo ANDESLOG_TAILSCALE_SETUP_READY
'@.Replace('__SCRIPT__', $encoded)
}

function New-StatusCommand([string]$route, [bool]$requireAwsTag = $false) {
    $requiredTag = if ($requireAwsTag) { 'tag:andeslog-aws-router' } else { '' }
    return @'
set -eu
(tailscale status --json 2>/dev/null | python3 -c 'import json,sys; d=json.load(sys.stdin); s=d.get("Self") or {}; tag="__TAG__"; ok=d.get("BackendState")=="Running" and all(r in (s.get("AllowedIPs") or []) for r in "__ROUTE__".split(",")) and (not tag or tag in (s.get("Tags") or [])); print(("ANDESLOG_ROUTE_READY" if ok else "ANDESLOG_ROUTE_PENDING") + " name=" + str(s.get("HostName", "")) + " ips=" + ",".join(s.get("TailscaleIPs") or []) + " tags=" + ",".join(s.get("Tags") or []))' 2>/dev/null) || echo ANDESLOG_ROUTE_PENDING
'@.Replace('__ROUTE__', $route).Replace('__TAG__', $requiredTag)
}

foreach ($instanceId in $awsIds) {
    Write-Host "[Tailscale] Esperando el agente de $instanceId..."
    $online = $false
    for ($i = 0; $i -lt 60; $i++) {
        $status = & aws ssm describe-instance-information --region $AwsRegion --filters "Key=InstanceIds,Values=$instanceId" --query 'InstanceInformationList[0].PingStatus' --output text
        if ($LASTEXITCODE -ne 0) { throw 'No se pudo consultar Systems Manager.' }
        if (($status | Out-String).Trim() -eq 'Online') { $online = $true; break }
        if (($i % 6) -eq 0) { Write-Host "[Tailscale] Esperando a $instanceId..." }
        Start-Sleep -Seconds 5
    }
    if (-not $online) { throw "El router $instanceId no se registro en Systems Manager." }
}

Write-Host '[Tailscale] Preparando los routers sin claves en Terraform...'
$endpoints = @()
foreach ($instanceId in $awsIds) {
    # The first AWS apply creates both the private route and router. On a fresh
    # VPC cloud-init can race the route-table association and fail to download
    # Tailscale. Once Terraform has finished, safely retry the official
    # installer through SSM before enrolling the device.
    $null = Invoke-AwsRouter (New-AwsBootstrapRecoveryCommand) $instanceId
    if ($HighAvailability) {
        $scriptPath = Join-Path $PSScriptRoot 'tailscale-ha-configure-aws.sh'
        $encoded = [Convert]::ToBase64String([IO.File]::ReadAllBytes($scriptPath))
        $null = Invoke-AwsRouter "(timeout 150s cloud-init status --wait >/dev/null 2>&1 || (command -v tailscale >/dev/null && systemctl is-active --quiet tailscaled)) && (echo $encoded | base64 -d | bash -s -- $FilesIp >/dev/null 2>&1)" $instanceId
    }
    $endpoints += @{ name = "AWS $instanceId"; output = (Invoke-AwsRouter (New-EnrollmentCommand $awsRoute) $instanceId) }
}
foreach ($vmName in $azureNames) {
    $endpoints += @{ name = "Azure $vmName"; output = (Invoke-AzureRouter (New-EnrollmentCommand $azureRoute) $vmName) }
}
$needLogin = $false
foreach ($endpoint in $endpoints) {
    $urlMatch = [regex]::Match($endpoint.output, 'https://login\.tailscale\.com/a/[A-Za-z0-9]+')
    if ($urlMatch.Success) { $needLogin = $true; Write-Host "[Tailscale] Autoriza el router $($endpoint.name): $($urlMatch.Value)" }
    elseif ($endpoint.output -notmatch 'ANDESLOG_AUTHENTICATED') {
        $diagnostic = ([string]$endpoint.output) -replace 'https://login\.tailscale\.com/a/\S+', '[enlace oculto]' -replace 'tskey-[^\s]+', '[clave oculta]'
        if ($diagnostic.Length -gt 300) { $diagnostic = $diagnostic.Substring(0, 300) }
        throw "No se pudo preparar el router $($endpoint.name). $diagnostic"
    }
}

function Request-RouteApproval {
    Write-Host '[Tailscale] Termina de autorizar los enlaces anteriores si se mostraron.'
    Write-Host "[Tailscale] En https://console.tailscale.com/admin/machines aprueba $awsRoute para cada router AWS y $azureRoute para cada router Azure."
    Write-Host "[Tailscale] Si cambio la IP de Files, actualiza en Access controls la regla TCP 445 y sus pruebas para $FilesIp; conserva las demas reglas existentes."
    if ($HighAvailability) { Write-Host '[Tailscale] Etiqueta ambos routers AWS como tag:andeslog-aws-router y permite solo TCP 445 a Azure Files para esa etiqueta en Access controls.' }
    [void](Read-Host 'Cuando termines, presiona Enter para comprobar')
}
if ($needLogin) { Request-RouteApproval }
for ($attempt = 1; $attempt -le 3; $attempt++) {
    $allReady = $true
    $observedAddresses = @{}
    $index = 0
    foreach ($instanceId in $awsIds) {
        $status = Invoke-AwsRouter (New-StatusCommand $awsRoute ([bool]$HighAvailability)) $instanceId
        Write-Host "[Tailscale] $instanceId $($status.Trim())"
        if ($status -notmatch 'ANDESLOG_ROUTE_READY') { $allReady = $false }
        else { $observedAddresses[('aws-' + @('a', 'b')[$index])] = Get-AndeslogTailscaleIPv4 $status }
        $index++
    }
    $index = 0
    foreach ($vmName in $azureNames) {
        $status = Invoke-AzureRouter (New-StatusCommand $azureRoute) $vmName
        Write-Host "[Tailscale] $vmName $($status.Trim())"
        if ($status -notmatch 'ANDESLOG_ROUTE_READY') { $allReady = $false }
        else { $observedAddresses[('azure-' + @('a', 'b', 'c')[$index])] = Get-AndeslogTailscaleIPv4 $status }
        $index++
    }
    if ($allReady) {
        if ($expectedAddresses) {
            $differences = @(Get-AndeslogTailscaleAddressDifferences $expectedAddresses $observedAddresses)
            if ($differences.Count -gt 0) {
                $allReady = $false
                Write-Host '[Tailscale] Las IP no coinciden con el inventario. Ajusta las direcciones en la consola antes de activar las rutas:'
                $differences | ForEach-Object { Write-Host "[Tailscale] $_" }
            }
        } elseif ($HighAvailability) {
            Save-AndeslogTailscaleAddresses $AddressFile $observedAddresses
            Write-Host "[Tailscale] Direcciones registradas en $AddressFile. Conserva este archivo para las siguientes recreaciones."
        }
    }
    if ($allReady) {
        Write-Host '[Tailscale] Todos los routers estan vinculados y sus rutas aprobadas.'
        exit 0
    }
    Request-RouteApproval
}
throw 'Los routers o sus rutas aun no estan autorizados. Corrige la autorizacion y vuelve a ejecutar el mismo comando de despliegue.'
