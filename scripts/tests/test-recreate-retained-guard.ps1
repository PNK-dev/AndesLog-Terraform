$ErrorActionPreference = 'Stop'
$blocked = $false
try {
    & (Join-Path $PSScriptRoot '..\lab.ps1') -Action Recreate -ConfirmDataLoss
} catch {
    if ($_.Exception.Message -notlike 'Recreate ya no se admite:*') { throw }
    $blocked = $true
}
if (-not $blocked) { throw 'Recreate debe detenerse antes de cualquier consulta o baja cloud.' }
Write-Output 'Legacy Recreate rejected before cloud access; explicit data adoption is required.'
