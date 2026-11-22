#requires -Version 5.1
<#
.SYNOPSIS
  Crea o consulta un snapshot manual cifrado de la base ERP en la cuenta prevista.
.EXAMPLE
  .\scripts\backup-rds.ps1 -Action Create -Execute
.EXAMPLE
  .\scripts\backup-rds.ps1 -Action Status -SnapshotId andeslog-lab-manual-20261113090000
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateSet('Create', 'Status')]
    [string]$Action,
    [switch]$Execute,
    [string]$SnapshotId = '',
    [string]$DbIdentifier = '',
    [string]$Region = '',
    [string]$ExpectedAwsAccount = '740512966122',
    [string]$ExpectedHcpOrganization = 'AndesLog'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$awsRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\environments\lab\aws'))

function Invoke-AwsSnapshotCommand([string[]]$Arguments) {
    # Some native CLI versions write progress messages to stderr on success.
    # The arguments contain identifiers only, never database credentials.
    $previous = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $output = & aws @Arguments 2>&1
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $previous }
    if ($code -ne 0) { throw "AWS CLI no completó la operación RDS (código $code). Revisa cuenta, permisos y región." }
    return (@($output | ForEach-Object { $_.ToString() }) -join "`n").Trim()
}

function Get-CheckedSnapshot([string]$Id, [string]$DbId, [string]$Region, [string]$Account) {
    $query = 'DBSnapshots[0].{id:DBSnapshotIdentifier,db:DBInstanceIdentifier,arn:DBSnapshotArn,status:Status,encrypted:Encrypted,type:SnapshotType}'
    $raw = Invoke-AwsSnapshotCommand @('rds', 'describe-db-snapshots', '--db-snapshot-identifier', $Id, '--region', $Region, '--query', $query, '--output', 'json', '--no-cli-pager')
    try { $snapshot = $raw | ConvertFrom-Json -ErrorAction Stop } catch { throw 'No se pudo interpretar la respuesta de RDS sobre el snapshot.' }
    if ($null -eq $snapshot -or $snapshot.id -cne $Id -or $snapshot.db -cne $DbId -or
        $snapshot.arn -cne "arn:aws:rds:${Region}:${Account}:snapshot:${Id}" -or
        $snapshot.encrypted -ne $true -or $snapshot.type -cne 'manual') {
        throw 'El snapshot no coincide con la cuenta, región, base o cifrado esperados.'
    }
    return $snapshot
}

function New-CheckedSnapshot([string]$Id, [string]$DbId, [string]$Region, [string]$Account) {
    $query = 'DBInstances[0].{id:DBInstanceIdentifier,status:DBInstanceStatus,engine:Engine,encrypted:StorageEncrypted}'
    $raw = Invoke-AwsSnapshotCommand @('rds', 'describe-db-instances', '--db-instance-identifier', $DbId, '--region', $Region, '--query', $query, '--output', 'json', '--no-cli-pager')
    try { $db = $raw | ConvertFrom-Json -ErrorAction Stop } catch { throw 'No se pudo interpretar la respuesta de RDS sobre la base.' }
    if ($null -eq $db -or $db.id -cne $DbId -or $db.engine -cne 'postgres' -or $db.encrypted -ne $true -or
        $db.status -notin @('available', 'storage-optimization')) {
        throw 'La base no coincide con PostgreSQL cifrado y disponible; no se crea el snapshot.'
    }
    $query = 'DBSnapshot.{id:DBSnapshotIdentifier,db:DBInstanceIdentifier,arn:DBSnapshotArn,encrypted:Encrypted,type:SnapshotType}'
    Write-Host "Solicitando snapshot $Id. Anota este identificador por si se interrumpe la solicitud."
    try {
        $raw = Invoke-AwsSnapshotCommand @('rds', 'create-db-snapshot', '--db-instance-identifier', $DbId, '--db-snapshot-identifier', $Id, '--region', $Region,
            '--tags', 'Key=Project,Value=AndesLog', 'Key=Purpose,Value=manual-retained-backup', '--query', $query, '--output', 'json', '--no-cli-pager')
    } catch { throw "No se confirmó la solicitud; revisa en RDS si existe el snapshot $Id antes de reintentar." }
    try { $created = $raw | ConvertFrom-Json -ErrorAction Stop } catch { throw "No se pudo verificar la creación; revisa en RDS si existe el snapshot $Id antes de reintentar." }
    if ($null -eq $created -or $created.id -cne $Id -or $created.db -cne $DbId -or
        $created.arn -cne "arn:aws:rds:${Region}:${Account}:snapshot:${Id}" -or $created.encrypted -ne $true -or $created.type -cne 'manual') {
        throw "La respuesta de creación no coincide; revisa en RDS si existe el snapshot $Id antes de reintentar."
    }
    Write-Host "Snapshot $Id solicitado. Puede tardar varios minutos y genera cargos hasta que se elimine."
    try {
        $null = Invoke-AwsSnapshotCommand @('rds', 'wait', 'db-snapshot-available', '--db-snapshot-identifier', $Id, '--region', $Region, '--no-cli-pager')
    } catch { throw "La espera del snapshot $Id no terminó correctamente; revisa su estado en RDS antes de reintentar." }
    $snapshot = Get-CheckedSnapshot $Id $DbId $Region $Account
    if ($snapshot.status -cne 'available') { throw "El snapshot $Id todavía no está disponible." }
    return $snapshot
}

try {
    if (-not (Get-Command aws -ErrorAction SilentlyContinue) -or -not (Get-Command terraform -ErrorAction SilentlyContinue)) {
        throw 'Se necesitan AWS CLI y Terraform en PATH.'
    }
    if ($Action -eq 'Create' -and -not $Execute) { throw 'Para crear una copia facturable, indica -Action Create -Execute.' }
    if ($Action -eq 'Status' -and -not $SnapshotId) { throw 'Para consultar una copia, indica -SnapshotId con su identificador.' }
    if (($DbIdentifier -or $Region) -and ($Action -ne 'Status' -or -not $DbIdentifier -or -not $Region)) {
        throw 'DbIdentifier y Region solo se aceptan juntos para Status después de eliminar el estado de la base.'
    }
    if (-not $SnapshotId) { $SnapshotId = 'andeslog-lab-manual-' + (Get-Date).ToUniversalTime().ToString('yyyyMMddHHmmss') }
    $snapshotPattern = if ($Action -eq 'Create') { '^andeslog-lab-manual-[a-z0-9-]{1,200}$' } else { '^andeslog-lab-(manual|final)-[a-z0-9-]{1,200}$' }
    if ($SnapshotId -cnotmatch $snapshotPattern -or $SnapshotId -match '--' -or $SnapshotId.EndsWith('-')) {
        throw 'SnapshotId debe usar el prefijo andeslog-lab-manual- (Status también admite andeslog-lab-final-) y contener solo letras minúsculas, números y guiones.'
    }
    $account = Invoke-AwsSnapshotCommand @('sts', 'get-caller-identity', '--query', 'Account', '--output', 'text', '--no-cli-pager')
    if ($account -cne $ExpectedAwsAccount) { throw 'La cuenta AWS activa no coincide con la cuenta esperada.' }
    if ($DbIdentifier -and $Region) {
        $dbId = $DbIdentifier
        $region = $Region
    } else {
        if (-not $env:TF_CLOUD_ORGANIZATION) { $env:TF_CLOUD_ORGANIZATION = $ExpectedHcpOrganization }
        if ($env:TF_CLOUD_ORGANIZATION -cne $ExpectedHcpOrganization) { throw 'La organización HCP no coincide con la organización esperada.' }
        Push-Location $awsRoot
        try {
            $dbId = (& terraform output -raw db_instance_identifier 2>$null | Out-String).Trim()
            if ($LASTEXITCODE -ne 0 -or -not $dbId) { throw 'No se pudo leer la base desde el estado Terraform AWS.' }
            $region = (& terraform output -raw aws_region 2>$null | Out-String).Trim()
            if ($LASTEXITCODE -ne 0 -or -not $region) { throw 'No se pudo leer la región desde el estado Terraform AWS.' }
        } finally { Pop-Location }
    }
    if ($dbId -cnotmatch '^[a-z][a-z0-9-]{0,62}$' -or $region -cnotmatch '^[a-z0-9-]+$') { throw 'Identificador de base o región no válidos.' }
    $snapshot = if ($Action -eq 'Create') { New-CheckedSnapshot $SnapshotId $dbId $region $account } else { Get-CheckedSnapshot $SnapshotId $dbId $region $account }
    Write-Host "Estado: $($snapshot.status); snapshot: $($snapshot.id); ARN: $($snapshot.arn)"
    if ($Action -eq 'Create') { Write-Host 'El snapshot manual sobrevive a Destroy y seguirá generando cargos hasta que lo elimines. No se ha probado la restauración.' }
} catch {
    Write-Error $_.Exception.Message
    exit 1
}
