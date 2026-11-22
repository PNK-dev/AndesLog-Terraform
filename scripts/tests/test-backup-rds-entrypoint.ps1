#requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$global:andeslogTestCommands = @()
$global:andeslogTestAccount = '123456789012'
$global:andeslogTestDb = 'andeslog-lab-postgres'
$global:andeslogTestRegion = 'us-east-1'
$global:andeslogTestSnapshotId = ''
$global:andeslogTestSnapshotArn = ''
$global:andeslogTestTerraformCalls = 0

function terraform {
    $global:andeslogTestTerraformCalls++
    $global:LASTEXITCODE = 0
    if ($args -contains 'db_instance_identifier') { return $global:andeslogTestDb }
    if ($args -contains 'aws_region') { return $global:andeslogTestRegion }
    throw 'Output Terraform inesperado.'
}
function aws {
    $global:LASTEXITCODE = 0
    $global:andeslogTestCommands += "$($args[0]) $($args[1])"
    if ($args[0] -eq 'sts') { return $global:andeslogTestAccount }
    if ($args[1] -eq 'describe-db-instances') {
        return (@{ id = $global:andeslogTestDb; status = 'available'; engine = 'postgres'; encrypted = $true } | ConvertTo-Json -Compress)
    }
    if ($args[1] -eq 'create-db-snapshot') {
        $index = [array]::IndexOf($args, '--db-snapshot-identifier')
        $global:andeslogTestSnapshotId = $args[$index + 1]
        $global:andeslogTestSnapshotArn = "arn:aws:rds:$($global:andeslogTestRegion):$($global:andeslogTestAccount):snapshot:$($global:andeslogTestSnapshotId)"
        if ($args -notcontains 'Key=Project,Value=AndesLog' -or $args -notcontains 'Key=Purpose,Value=manual-retained-backup') { throw 'Faltan etiquetas.' }
    }
    if ($args[1] -eq 'wait') { return '' }
    if ($args[1] -in @('create-db-snapshot', 'describe-db-snapshots')) {
        return (@{ id = $global:andeslogTestSnapshotId; db = $global:andeslogTestDb; arn = $global:andeslogTestSnapshotArn; status = 'available'; encrypted = $true; type = 'manual' } | ConvertTo-Json -Compress)
    }
    throw 'Operación AWS inesperada.'
}

$backup = Join-Path $PSScriptRoot '..\backup-rds.ps1'
$savedOrg = $env:TF_CLOUD_ORGANIZATION
try {
    $env:TF_CLOUD_ORGANIZATION = 'AndesLog'
    & $backup -Action Create -Execute -ExpectedAwsAccount $global:andeslogTestAccount
    if (-not $global:andeslogTestSnapshotId -or $global:andeslogTestTerraformCalls -ne 2 -or $global:andeslogTestCommands -notcontains 'rds create-db-snapshot') {
        throw 'El comando completo no creó y verificó la copia simulada.'
    }
    $global:andeslogTestTerraformCalls = 0
    & $backup -Action Status -SnapshotId $global:andeslogTestSnapshotId -DbIdentifier $global:andeslogTestDb -Region $global:andeslogTestRegion -ExpectedAwsAccount $global:andeslogTestAccount
    if ($global:andeslogTestTerraformCalls -ne 0) { throw 'Status después de Destroy no debe necesitar outputs del estado Terraform.' }
    $global:andeslogTestSnapshotId = 'andeslog-lab-final-20261117000000-1234abcd'
    $global:andeslogTestSnapshotArn = "arn:aws:rds:$($global:andeslogTestRegion):$($global:andeslogTestAccount):snapshot:$($global:andeslogTestSnapshotId)"
    $global:andeslogTestCommands = @()
    & $backup -Action Status -SnapshotId $global:andeslogTestSnapshotId -DbIdentifier $global:andeslogTestDb -Region $global:andeslogTestRegion -ExpectedAwsAccount $global:andeslogTestAccount
    if ($global:andeslogTestTerraformCalls -ne 0 -or ($global:andeslogTestCommands -join ',') -cne 'sts get-caller-identity,rds describe-db-snapshots') { throw 'La copia final debe poder consultarse sin estado ni escrituras.' }
    Write-Host 'OK: flujo completo simulado y consulta después de eliminar el estado.'
} finally {
    $env:TF_CLOUD_ORGANIZATION = $savedOrg
    Remove-Item function:aws, function:terraform -ErrorAction SilentlyContinue
    Remove-Variable andeslogTestCommands, andeslogTestAccount, andeslogTestDb, andeslogTestRegion, andeslogTestSnapshotId, andeslogTestSnapshotArn, andeslogTestTerraformCalls -Scope Global -ErrorAction SilentlyContinue
}
