$ErrorActionPreference = 'Stop'
$enroll = Join-Path (Split-Path -Parent $PSScriptRoot) 'tailscale-enroll.ps1'
$global:mockMode = 'ready'
$global:mockPrompts = 0
$global:mockAwsCommand = ''
$global:seenCommands = @()
$global:mockMismatch = $false
$addressFile = Join-Path ([IO.Path]::GetTempPath()) ('andeslog-address-test-' + [guid]::NewGuid().ToString('N') + '.json')
function global:Start-Sleep { param($Seconds) }
function global:Read-Host { param($Prompt) $global:mockPrompts++; return '' }
function global:aws {
    $global:LASTEXITCODE = 0
    if ($args -contains 'describe-instance-information') { return 'Online' }
    if ($args -contains 'send-command') {
        $i = [Array]::IndexOf($args, '--parameters')
        $path = ([string]$args[$i + 1]).Substring(7)
        $global:mockAwsCommand = (Get-Content -LiteralPath $path -Raw | ConvertFrom-Json).commands[0]
        $global:seenCommands += $global:mockAwsCommand
        return '11111111-1111-1111-1111-111111111111'
    }
    if ($args -contains 'get-command-invocation') {
        $instance = [string]$args[([Array]::IndexOf($args, '--instance-id') + 1)]
        $ip = if ($instance.EndsWith('1')) { '100.64.1.2' } else { '100.64.1.1' }
        $output = if ($global:mockAwsCommand -match 'ANDESLOG_ROUTE_READY') { "ANDESLOG_ROUTE_READY name=aws ips=$ip,fd00::1 tags=tag:andeslog-aws-router" }
                  elseif ($global:mockMode -eq 'login') { 'https://login.tailscale.com/a/testaws' }
                  else { 'ANDESLOG_AUTHENTICATED' }
        return (@{ Status = 'Success'; StandardOutputContent = $output; StandardErrorContent = '' } | ConvertTo-Json -Compress)
    }
    throw 'AWS inesperado en prueba.'
}
function global:az {
    $global:LASTEXITCODE = 0
    $i = [Array]::IndexOf($args, '--scripts')
    $scriptArg = [string]$args[$i + 1]
    if (-not $scriptArg.StartsWith('@')) { throw 'Azure debe recibir un archivo de script, no un argumento multilinea.' }
    $command = Get-Content -LiteralPath $scriptArg.Substring(1) -Raw
    $global:seenCommands += $command
    $vmName = [string]$args[([Array]::IndexOf($args, '--name') + 1)]
    $ip = if ($vmName.EndsWith('-b')) { '100.64.1.4' } elseif ($vmName.EndsWith('-c')) { '100.64.1.5' } else { '100.64.1.3' }
    if ($global:mockMismatch -and $vmName.EndsWith('-b')) { $ip = '100.64.1.77' }
    $output = if ($command -match 'ANDESLOG_ROUTE_READY') { "ANDESLOG_ROUTE_READY name=azure ips=$ip,fd00::1 tags=" }
              elseif ($global:mockMode -eq 'login') { 'https://login.tailscale.com/a/testazure' }
              else { 'ANDESLOG_AUTHENTICATED' }
    return (@{ value = @(@{ message = $output }) } | ConvertTo-Json -Depth 5 -Compress)
}
try {
    & $enroll -AwsInstanceId 'i-0123456789abcdef0' -AzureVmName 'andeslog-test' -AzureResourceGroup 'andeslog-lab-rg' -FilesIp '10.20.11.4' -AddressFile $addressFile
    if ($global:mockPrompts -ne 0) { throw 'No debe pedir aprobacion cuando las rutas ya estan listas.' }
    $global:mockMode = 'login'
    & $enroll -AwsInstanceId 'i-0123456789abcdef0' -AzureVmName 'andeslog-test' -AzureResourceGroup 'andeslog-lab-rg' -FilesIp '10.20.11.4' -AddressFile $addressFile
    if ($global:mockPrompts -ne 1) { throw 'Debe pedir aprobacion de los routers nuevos.' }
    if (-not ($global:seenCommands -match '10\.10\.11\.0/24') -or -not ($global:seenCommands -match '10\.20\.11\.4/32')) { throw 'Rutas no incluidas en la configuracion.' }
    $enrollmentCommands = @($global:seenCommands | Where-Object { $_ -match 'cloud-init status --wait' })
    if ($enrollmentCommands.Count -ne 4 -or @($enrollmentCommands | Where-Object { $_ -notmatch 'timeout 150s cloud-init status --wait' }).Count -ne 0) {
        throw 'Cada registro debe limitar la espera de cloud-init para evitar bloqueos indefinidos.'
    }
    if ($global:seenCommands -match 'tskey-') { throw 'No deben enviarse claves Tailscale mediante comandos.' }
    $global:mockMode = 'ready'
    $global:seenCommands = @()
    & $enroll -AwsInstanceId 'i-0123456789abcdef0' -AzureVmName 'andeslog-test-a' -AzureResourceGroup 'andeslog-lab-rg' -FilesIp '10.20.11.4' -HighAvailability -AdditionalAwsInstanceIds 'i-0123456789abcdef1' -AdditionalAzureVmNames 'andeslog-test-b,andeslog-test-c' -AddressFile $addressFile
    if (@($global:seenCommands | Where-Object { $_ -match '10\.10\.11\.0/24,10\.10\.12\.0/24' }).Count -lt 2) { throw 'Todos los routers AWS deben anunciar ambas subredes.' }
    if (@($global:seenCommands | Where-Object { $_ -match '10\.20\.11\.4/32' }).Count -lt 3) { throw 'Cada router Azure debe anunciar el endpoint privado.' }
    if (@($global:seenCommands | Where-Object { $_ -match 'base64 -d \| bash' }).Count -ne 2) { throw 'Cada router AWS debe configurar su ruta local.' }
    if (@($global:seenCommands | Where-Object { $_ -match 'base64 -d \| bash -s -- 10\.20\.11\.4' }).Count -ne 2) { throw 'Cada router AWS debe limitar SNAT al endpoint Files actual.' }
    if (@($global:seenCommands | Where-Object { $_ -match 'tag:andeslog-aws-router' -and $_ -match 'ANDESLOG_ROUTE_READY' }).Count -ne 2) { throw 'HA debe comprobar la etiqueta de ambos routers AWS.' }
    if (-not (Test-Path -LiteralPath $addressFile)) { throw 'Debe guardarse el inventario de las cinco IP verificadas.' }
    $previousInventory = Get-Content -LiteralPath $addressFile -Raw
    $global:mockMismatch = $true
    $blocked = $false
    try {
        & $enroll -AwsInstanceId 'i-0123456789abcdef0' -AzureVmName 'andeslog-test-a' -AzureResourceGroup 'andeslog-lab-rg' -FilesIp '10.20.11.4' -HighAvailability -AdditionalAwsInstanceIds 'i-0123456789abcdef1' -AdditionalAzureVmNames 'andeslog-test-b,andeslog-test-c' -AddressFile $addressFile
    } catch { $blocked = $true }
    if (-not $blocked) { throw 'Una IP distinta debe impedir la activación de rutas HA.' }
    if ((Get-Content -LiteralPath $addressFile -Raw) -cne $previousInventory) { throw 'El inventario original no debe sobrescribirse.' }
    Write-Output 'Tailscale enrollment: existing and new router scenarios passed.'
} finally {
    if (Test-Path -LiteralPath $addressFile) { Remove-Item -LiteralPath $addressFile -Force }
    Remove-Item function:aws, function:az, function:Start-Sleep, function:Read-Host -ErrorAction SilentlyContinue
}
