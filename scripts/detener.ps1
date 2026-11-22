#requires -Version 5.1
param([switch]$Confirmar, [switch]$IncluirDNS)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'entrypoint-settings.ps1')
Write-Host '[AndesLog] Se eliminaran los recursos activos de AWS y Azure, incluida la base PostgreSQL.'
Write-Host '[AndesLog] Se conservaran un snapshot final RDS, Azure Files, su copia secundaria y los Blob de datos; pueden seguir generando cargos. El DNS solo permanece si su estado separado no se destruye.'
if ($IncluirDNS) { Write-Host '[AndesLog] Tambien se eliminara Traffic Manager. El CNAME externo quedara apuntando a un nombre liberado.' }
if (-not $Confirmar) {
    $answer = Read-Host 'Escribe ELIMINAR para continuar'
    if ($answer -cne 'ELIMINAR') { throw 'Baja cancelada; no se modificaron recursos.' }
}
Select-AndeslogAwsSession
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'lab.ps1') -Action Destroy -ConfirmDataLoss
if ($LASTEXITCODE -ne 0) { throw "La baja se detuvo con codigo $LASTEXITCODE. Revisa el mensaje y vuelve a ejecutar este comando." }
if ($IncluirDNS) {
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'detener-dns.ps1')
    if ($LASTEXITCODE -ne 0) { throw "La baja del DNS se detuvo con codigo $LASTEXITCODE; revisa el estado DNS." }
}
Write-Host '[AndesLog] En Tailscale Machines, elimina manualmente los cinco routers desconectados si deseas limpiar el registro; guarda antes el inventario de IP.'
