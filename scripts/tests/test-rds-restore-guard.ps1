$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'rds-restore-guard.ps1')

$snapshot = 'andeslog-lab-manual-baja-20261116'
if ((Resolve-AndeslogRdsRestoreSnapshot $snapshot '' '' $false) -cne $snapshot) { throw 'Una base nueva debe admitir la copia solicitada.' }
if ((Resolve-AndeslogRdsRestoreSnapshot '' $snapshot '' $false) -cne $snapshot) { throw 'La reanudación debe conservar el snapshot elegido.' }
if ((Resolve-AndeslogRdsRestoreSnapshot '' '' $snapshot $true) -cne $snapshot) { throw 'Un clon debe conservar la opción de restauración ya aplicada.' }
foreach ($case in @(
    @{ Requested = 'otra-copia'; Saved = ''; Existing = $snapshot; Exists = $true },
    @{ Requested = $snapshot; Saved = ''; Existing = ''; Exists = $true },
    @{ Requested = ''; Saved = 'otra-copia'; Existing = $snapshot; Exists = $true },
    @{ Requested = 'nombre con espacios'; Saved = ''; Existing = ''; Exists = $false }
)) {
    $failed = $false
    try { $null = Resolve-AndeslogRdsRestoreSnapshot $case.Requested $case.Saved $case.Existing $case.Exists } catch { $failed = $true }
    if (-not $failed) { throw 'La selección insegura debió bloquearse.' }
}
$policy = Get-AndeslogRdsDestroySnapshotPolicy "skip_final_snapshot = false`nfinal_snapshot_identifier = `"andeslog-lab-final-abc`""
if ($policy.skip -or $policy.id -cne 'andeslog-lab-final-abc') { throw 'Se debe usar el snapshot registrado en el estado.' }
if (-not (Get-AndeslogRdsDestroySnapshotPolicy 'skip_final_snapshot = true').skip) { throw 'Se debe detectar la ausencia de snapshot final.' }
$blocked = $false
try { $null = Get-AndeslogRdsDestroySnapshotPolicy 'skip_final_snapshot = false' } catch { $blocked = $true }
if (-not $blocked) { throw 'Una política incompleta debe detener la baja.' }
Write-Output 'RDS restore guard: new, resumed, existing and unsafe selections passed.'
$pending = @{ id='andeslog-final-valid'; db='andeslog-lab-postgres'; region='us-east-1'; account='123456789012' }
Assert-AndeslogPendingRdsSnapshot $pending '123456789012' 'us-east-1' 'andeslog-lab-postgres'
foreach ($field in @('id','db','region','account')) {
    $invalid = $pending.Clone(); $invalid[$field] = 'unexpected/value'
    $blocked = $false
    try { Assert-AndeslogPendingRdsSnapshot $invalid '123456789012' 'us-east-1' 'andeslog-lab-postgres' } catch { $blocked = $true }
    if (-not $blocked) { throw "Se acepto un inventario inconsistente: $field" }
}
Write-Output 'Pending snapshot identity checks passed.'
