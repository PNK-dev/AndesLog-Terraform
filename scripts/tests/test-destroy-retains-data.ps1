$ErrorActionPreference = 'Stop'
$repo = Join-Path ([IO.Path]::GetTempPath()) ('andeslog-destroy-test-' + [guid]::NewGuid().ToString('N'))
$awsRoot = Join-Path $repo 'aws'
$azureRoot = Join-Path $repo 'azure'
$awsOverlay = Join-Path $awsRoot 'settings.json'
$azureOverlay = Join-Path $azureRoot 'settings.json'
$ExpectedAwsAccount = '123456789012'
$ExpectedHcpOrganization = 'AndesLog'
$ExpectedAzureSubscription = '00000000-0000-0000-0000-000000000001'
$global:removed = @()
$global:destroyed = @()
$global:snapshotVerified = $false
$global:manualCreated = $false
$global:backupShouldFail = $false
$global:skipFinal = $false
$global:mockSnapshotId = 'andeslog-lab-final-20261116000000-00000001'
$global:awsDestroyFails = $false
$global:databaseGone = $false
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'rds-restore-guard.ps1')
$protected = @('azurerm_storage_share.corporate[0]', 'azurerm_storage_share.files_dr[0]',
    'azurerm_storage_container.backup_audit[0]', 'azurerm_storage_container.files_dr_checkpoint[0]',
    'azurerm_storage_container.erp_archive_dr[0]', 'azurerm_storage_container.erp_failover_intake[0]',
    'azurerm_storage_container.backups', 'azurerm_storage_container.erp_events[0]',
    'azurerm_storage_account.shared_files[0]', 'azurerm_storage_account.shared_files_existing[0]',
    'azurerm_storage_account.files_dr[0]', 'azurerm_storage_account.backups',
    'azurerm_storage_account.erp_events[0]', 'azurerm_storage_account.erp_archive_dr[0]', 'azurerm_resource_group.main')

function Say([string]$message) { }
function StopWebAsg([string]$name) { }
function Assert-AndeslogNoManagedRegionalBackup { }
function TfOutput([string]$root, [string]$name) {
    if ($global:databaseGone -and $name -in @('db_instance_identifier', 'aws_region')) { return '' }
    switch ($name) {
        'rds_backup_replication_enabled' { return 'false' }
        'db_instance_identifier' { return 'andeslog-lab-postgres' }
        'aws_region' { return 'us-east-1' }
        default { return '' }
    }
}
function ReadJson([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return @{} }
    $obj = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
    $hash = @{}
    foreach ($property in $obj.PSObject.Properties) { $hash[$property.Name] = $property.Value }
    return $hash
}
function SaveJson([string]$path, [object]$value) { [IO.File]::WriteAllText($path, ($value | ConvertTo-Json -Depth 5)) }
function GetRdsForDestroy([string]$name) {
    if ($global:databaseGone) { return $null }
    return [pscustomobject]@{ status = 'available'; protection = $false }
}
function Capture([string]$exe, [string[]]$arguments) {
    if ($exe -eq 'terraform' -and $arguments -contains 'show') {
        if ($global:skipFinal) { return 'skip_final_snapshot = true' }
        return "skip_final_snapshot = false`nfinal_snapshot_identifier = `"$global:mockSnapshotId`""
    }
    if ($exe -eq 'terraform') { if ($global:databaseGone) { return '' }; return 'aws_db_instance.main' }
    if ($exe -eq 'aws') {
        $id = $global:mockSnapshotId
        $global:snapshotVerified = $true
        return (@{ id = $id; db = 'andeslog-lab-postgres'; arn = "arn:aws:rds:us-east-1:123456789012:snapshot:$id"; status = 'available'; encrypted = $true; type = 'manual' } | ConvertTo-Json -Compress)
    }
    throw 'Consulta inesperada.'
}
function Native([string]$exe, [string[]]$arguments) {
    if ($exe -eq 'terraform' -and $arguments[0] -eq 'state' -and $arguments[1] -eq 'rm') { $global:removed += $arguments[-1]; return }
    if ($exe -eq 'aws' -and $arguments[0] -eq 'rds' -and $arguments[1] -eq 'wait') { return }
    if ($exe -eq 'powershell' -and $arguments -contains '-SnapshotId') {
        if ($global:backupShouldFail) { throw 'Snapshot simulado fallido.' }
        $global:mockSnapshotId = [string]$arguments[([Array]::IndexOf($arguments, '-SnapshotId') + 1)]
        $global:manualCreated = $true
        return
    }
    throw 'Acción inesperada.'
}
function global:terraform { $global:LASTEXITCODE = 0; return $protected }
function Tf([string]$root, [string[]]$arguments) {
    if ($arguments[0] -ne 'destroy') { throw 'Operación inesperada.' }
    if ($root -ceq $awsRoot) {
        if ($global:skipFinal -and -not $global:manualCreated) { throw 'Se intentó borrar RDS sin crear antes el snapshot manual.' }
        $global:destroyed += 'aws'
        if ($global:awsDestroyFails) { throw 'AWS failed after deleting RDS.' }
    } elseif ($root -ceq $azureRoot) {
        if (-not $global:snapshotVerified -or @($protected | Where-Object { $_ -cnotin $global:removed }).Count -gt 0) { throw 'No se protegieron todos los datos antes de la baja Azure.' }
        $global:destroyed += 'azure'
    } else { throw 'Root inesperado.' }
}
try {
    New-Item -ItemType Directory -Path $awsRoot, $azureRoot -Force | Out-Null
    $sourceFile = Join-Path (Split-Path -Parent $PSScriptRoot) 'lab.ps1'
    $tokens = $null; $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($sourceFile, [ref]$tokens, [ref]$errors)
    if ($errors.Count) { throw 'No se pudo analizar lab.ps1.' }
    $destroyFunction = $ast.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'DestroyLab' }, $true)
    if (-not $destroyFunction) { throw 'No se encontró DestroyLab.' }
    $scriptDirectoryLiteral = "'" + (Split-Path -Parent $PSScriptRoot).Replace("'", "''") + "'"
    $functionText = $destroyFunction.Extent.Text.Replace('$PSScriptRoot', $scriptDirectoryLiteral)
    . ([scriptblock]::Create($functionText))
    DestroyLab
    if (($global:destroyed -join ',') -cne 'aws,azure') { throw 'Orden de baja inesperado.' }
    if ($global:removed[-1] -cne 'azurerm_resource_group.main') { throw 'El grupo debe retirarse del estado después de sus datos.' }
    $inventory = ReadJson (Join-Path $repo '.lab-runtime\last-rds-final-snapshot.json')
    if ($inventory['id'] -notmatch '^andeslog-lab-final-' -or $inventory['account'] -cne $ExpectedAwsAccount) { throw 'Falta el inventario verificado del snapshot final.' }
    $global:removed = @(); $global:destroyed = @(); $global:snapshotVerified = $false; $global:skipFinal = $true
    DestroyLab
    if (-not $global:manualCreated -or (ReadJson (Join-Path $repo '.lab-runtime\last-rds-final-snapshot.json'))['id'] -notmatch '^andeslog-lab-manual-') { throw 'El estado antiguo debe quedar protegido por una copia manual.' }
    $global:removed = @(); $global:destroyed = @(); $global:manualCreated = $false; $global:backupShouldFail = $true
    $blocked = $false
    try { DestroyLab } catch { $blocked = $true }
    if (-not $blocked -or $global:destroyed.Count -ne 0 -or $global:removed.Count -ne 0) { throw 'Un snapshot fallido debe impedir toda baja posterior.' }
    $global:backupShouldFail = $false; $global:skipFinal = $false
    $global:mockSnapshotId = 'andeslog-lab-final-retry'; $global:awsDestroyFails = $true
    $blocked = $false
    try { DestroyLab } catch { $blocked = $true }
    $pendingPath = Join-Path $repo '.lab-runtime\pending-rds-final-snapshot.json'
    if (-not $blocked -or (ReadJson $pendingPath)['id'] -cne $global:mockSnapshotId) { throw 'Debe persistirse el snapshot antes del destroy interrumpido.' }
    $global:awsDestroyFails = $false; $global:databaseGone = $true; $global:snapshotVerified = $false
    $global:destroyed = @(); $global:removed = @()
    DestroyLab
    if (-not $global:snapshotVerified -or (Test-Path -LiteralPath $pendingPath) -or
        (ReadJson (Join-Path $repo '.lab-runtime\last-rds-final-snapshot.json'))['id'] -cne $global:mockSnapshotId) {
        throw 'La reanudacion sin outputs AWS debe verificar el mismo snapshot y actualizar el inventario.'
    }
    Write-Output 'Destroy safety: snapshot, retained data, teardown order and inventory passed.'
} finally {
    Remove-Item function:terraform -ErrorAction SilentlyContinue
    $resolved = [IO.Path]::GetFullPath($repo)
    $tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') + '\'
    if ($resolved.StartsWith($tempRoot, [StringComparison]::OrdinalIgnoreCase) -and (Split-Path $resolved -Leaf) -like 'andeslog-destroy-test-*' -and (Test-Path -LiteralPath $resolved)) {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
