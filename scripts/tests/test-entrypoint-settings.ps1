$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'entrypoint-settings.ps1')
$root = Join-Path ([IO.Path]::GetTempPath()) ('andeslog-settings-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $root | Out-Null
try {
    $path = Join-Path $root 'settings.json'
    $value = Resolve-AndeslogNotificationEmail '' '' $path { 'operator@example.org' }
    if ($value -cne 'operator@example.org') { throw 'No se acepto el correo solicitado.' }
    Save-AndeslogNotificationEmail $path $value
    if ((Resolve-AndeslogNotificationEmail '' '' $path { throw 'No se debe solicitar el correo de nuevo.' }) -cne $value) { throw 'No se recupero el correo guardado.' }
    if ((Resolve-AndeslogNotificationEmail 'new@example.org' 'env@example.org' $path { '' }) -cne 'new@example.org') { throw 'Prioridad de correo incorrecta.' }
    $rejected = $false
    try { Resolve-AndeslogNotificationEmail 'not-an-email' '' $path { '' } } catch { $rejected = $true }
    if (-not $rejected) { throw 'Se acepto un correo invalido.' }
    Write-Output 'Entrypoint settings: 4 scenarios passed.'
} finally {
    if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force }
    if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Force }
}
