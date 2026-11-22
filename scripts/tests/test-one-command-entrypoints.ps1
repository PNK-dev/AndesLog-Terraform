$ErrorActionPreference = 'Stop'
$scriptsRoot = Split-Path -Parent $PSScriptRoot
$root = Join-Path ([IO.Path]::GetTempPath()) ('andeslog-entrypoints-' + [guid]::NewGuid().ToString('N'))
$savedEmail = $env:TF_VAR_notification_email
$savedProfile = $env:AWS_PROFILE
$savedRegion = $env:AWS_REGION
$savedDefaultRegion = $env:AWS_DEFAULT_REGION
$global:called = @()
function global:aws {
    $global:LASTEXITCODE = 0
    if ($args -contains '--profile') { return '740512966122' }
    return '123456789012'
}
function global:powershell { $global:LASTEXITCODE = 0; $global:called += ,@($args) }
function global:Read-Host { param($Prompt) return 'CANCELAR' }
try {
    New-Item -ItemType Directory -Path $root | Out-Null
    $env:TF_VAR_notification_email = ''
    $env:AWS_PROFILE = ''
    & (Join-Path $scriptsRoot 'iniciar.ps1') -NotificationEmail 'operator@example.org' -SettingsFile (Join-Path $root 'settings.json') -TlsSettingsFile (Join-Path $root 'tls.json') -ErpDnsName 'erp.example.com' -ErpRoute53ZoneId 'Z123ABC'
    $deploy = $global:called[0] -join ' '
    foreach ($flag in @('-Action Deploy','-EnableRemoteAccess','-SkipIntercloudVpn','-DisableInstanceRefresh','-EnableTailscale','-EnableTailscaleHa','-EnableRdsRegionalBackups','-EnableManagedErpTls','-ErpDnsName erp.example.com','-ErpRoute53ZoneId Z123ABC')) {
        if (-not $deploy.Contains($flag)) { throw "Falta $flag en el despliegue." }
    }
    if ($env:TF_VAR_notification_email -cne 'operator@example.org') { throw 'Falta el correo para alertas.' }
    if ($env:AWS_PROFILE -cne 'andeslog-academy') { throw 'No se selecciono el perfil de la cuenta esperada.' }
    if ($env:AWS_REGION -cne 'us-east-1' -or $env:AWS_DEFAULT_REGION -cne 'us-east-1') { throw 'La CLI no usa la region del laboratorio.' }
    if ($global:called[0] -contains '-ResumeUninitializedBootstrap') { throw 'La reanudacion especial no debe activarse por defecto.' }
    $global:called = @()
    & (Join-Path $scriptsRoot 'iniciar.ps1') -NotificationEmail 'operator@example.org' -SettingsFile (Join-Path $root 'settings.json') -TlsSettingsFile (Join-Path $root 'tls.json') -ResumeUninitializedBootstrap
    if ($global:called.Count -ne 1 -or $global:called[0] -notcontains '-ResumeUninitializedBootstrap' -or $global:called[0] -notcontains 'Deploy') { throw 'El comando iniciar no reenvia la reanudacion explicita al despliegue.' }
    $global:called = @()
    $cancelled = $false
    try { & (Join-Path $scriptsRoot 'detener.ps1') } catch { $cancelled = $true }
    if (-not $cancelled -or $global:called.Count -ne 0) { throw 'La cancelacion debe detenerse antes de la baja.' }
    & (Join-Path $scriptsRoot 'detener.ps1') -Confirmar
    if (($global:called[0] -join ' ') -notmatch '-Action Destroy -ConfirmDataLoss') { throw 'La baja no delega al flujo protegido.' }
    $global:called = @()
    & (Join-Path $scriptsRoot 'detener.ps1') -Confirmar -IncluirDNS
    if ($global:called.Count -ne 2 -or ($global:called[1] -join ' ') -notmatch 'detener-dns.ps1') { throw 'La baja completa debe incluir la fase DNS.' }
    Write-Output 'One-command entrypoints: deploy, explicit bootstrap resume, cancel and destroy delegation passed.'
} finally {
    $env:TF_VAR_notification_email = $savedEmail
    $env:AWS_PROFILE = $savedProfile
    $env:AWS_REGION = $savedRegion
    $env:AWS_DEFAULT_REGION = $savedDefaultRegion
    $settings = Join-Path $root 'settings.json'
    if (Test-Path -LiteralPath $settings) { Remove-Item -LiteralPath $settings -Force }
    $tlsSettings = Join-Path $root 'tls.json'
    if (Test-Path -LiteralPath $tlsSettings) { Remove-Item -LiteralPath $tlsSettings -Force }
    if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Force }
    Remove-Item function:aws, function:powershell, function:Read-Host -ErrorAction SilentlyContinue
}
