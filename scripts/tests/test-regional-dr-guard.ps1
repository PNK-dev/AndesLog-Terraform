#requires -Version 5.1
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\regional-dr-guard.ps1')

function ExpectBlocked([scriptblock]$Operation) {
    try { & $Operation } catch {
        if ($_.Exception.Message -match 'evitar destruirla') { return }
        throw
    }
    throw 'Se esperaba que la protección impidiera continuar.'
}

$arn = 'arn:aws:secretsmanager:us-east-1:123456789012:secret:example'
$lambda = 'arn:aws:lambda:us-east-1:123456789012:function:rotation'
Assert-AndeslogRegionalState 'false' '' @{} '' ''
Assert-AndeslogRegionalState '' '' @{} '' ''
Assert-AndeslogRegionalState 'true' 'some-repo' @{ enable_aws_regional_dr = $true; rds_external_master_secret_arn = $arn; rds_external_rotation_lambda_arn = $lambda } $arn $lambda
ExpectBlocked { Assert-AndeslogRegionalState 'true' 'some-repo' @{} $arn $lambda }
ExpectBlocked { Assert-AndeslogRegionalState 'true' '' @{ enable_aws_regional_dr = 'false'; rds_external_master_secret_arn = $arn; rds_external_rotation_lambda_arn = $lambda } $arn $lambda }
ExpectBlocked { Assert-AndeslogRegionalState '' 'some-repo' @{} $arn $lambda }
ExpectBlocked { Assert-AndeslogRegionalState 'true' 'some-repo' @{ enable_aws_regional_dr = $true; rds_external_master_secret_arn = 'otro'; rds_external_rotation_lambda_arn = $lambda } $arn $lambda }
ExpectBlocked { Assert-AndeslogRegionalState 'true' 'some-repo' @{ enable_aws_regional_dr = $true; rds_external_master_secret_arn = $arn; rds_external_rotation_lambda_arn = $lambda } '' $lambda }
ExpectBlocked { Assert-AndeslogRegionalState 'true' 'some-repo' @{ enable_aws_regional_dr = $true; rds_external_master_secret_arn = $arn; rds_external_rotation_lambda_arn = 'otro' } $arn $lambda }
$cert = 'arn:aws:acm:us-west-2:123456789012:certificate/example'
Assert-AndeslogRegionalRuntimeReplication 'false' '' @{}
Assert-AndeslogRegionalRuntimeReplication 'true' 'replica-arn' @{ enable_dr_runtime_secret_replication = $true }
ExpectBlocked { Assert-AndeslogRegionalRuntimeReplication 'true' 'replica-arn' @{} }
ExpectBlocked { Assert-AndeslogRegionalRuntimeReplication '' 'replica-arn' @{ enable_dr_runtime_secret_replication = 'true' } }
Assert-AndeslogRegionalProbeNetwork 'false' '' @{}
Assert-AndeslogRegionalProbeNetwork 'true' 'sg-123' @{ enable_dr_probe_network = $true }
ExpectBlocked { Assert-AndeslogRegionalProbeNetwork 'true' 'sg-123' @{} }
ExpectBlocked { Assert-AndeslogRegionalProbeNetwork '' 'sg-123' @{ enable_dr_probe_network = 'true' } }
Assert-AndeslogRegionalCompute 'false' '' '' @{}
Assert-AndeslogRegionalCompute 'true' 'standby.example' $cert @{ enable_dr_erp_compute = $true; dr_alb_certificate_arn = $cert }
ExpectBlocked { Assert-AndeslogRegionalCompute 'true' 'standby.example' $cert @{} }
ExpectBlocked { Assert-AndeslogRegionalCompute 'true' '' $cert @{ enable_dr_erp_compute = $true; dr_alb_certificate_arn = 'other' } }
ExpectBlocked { Assert-AndeslogRegionalCompute '' 'standby.example' $cert @{ enable_dr_erp_compute = 'true'; dr_alb_certificate_arn = $cert } }
Assert-AndeslogRegionalExperimentNotAutomated @{}
Assert-AndeslogFilesCheckpoint 'false' @{}
Assert-AndeslogFilesDrGateway '' @{}
Assert-AndeslogFilesDrGateway 'gateway-dr' @{ enable_files_dr_gateway = $true }
ExpectBlocked { Assert-AndeslogFilesDrGateway 'gateway-dr' @{} }
ExpectBlocked { Assert-AndeslogFilesDrGateway 'gateway-dr' @{ enable_files_dr_gateway = 'true' } }
ExpectBlocked { Assert-AndeslogFilesDrGateway 'gateway-dr' @{ enable_files_dr_gateway = $false } }
Assert-AndeslogFilesCheckpoint 'true' @{ enable_files_dr_checkpoint = $true }
ExpectBlocked { Assert-AndeslogFilesCheckpoint 'true' @{} }
ExpectBlocked { Assert-AndeslogFilesCheckpoint 'true' @{ enable_files_dr_checkpoint = 'true' } }
Assert-AndeslogEventArchiveReplication 'false' @{}
Assert-AndeslogEventArchiveReplication 'true' @{ enable_erp_event_archive_replication = $true }
ExpectBlocked { Assert-AndeslogEventArchiveReplication 'true' @{} }
ExpectBlocked { Assert-AndeslogEventArchiveReplication 'true' @{ enable_erp_event_archive_replication = 'true' } }
Assert-AndeslogIngressDrNotAutomated 'false' @{}
ExpectBlocked { Assert-AndeslogIngressDrNotAutomated 'true' @{} }
ExpectBlocked { Assert-AndeslogIngressDrNotAutomated 'false' @{ enable_erp_failover_ingest = $true } }
$replicaArn = 'arn:aws:rds:us-west-2:123456789012:auto-backup:ab-test123'
$backupSettings = [pscustomobject]@{ enabled = $true; region = 'us-west-2'; retention_days = 7; kms_alias = 'alias/aws/rds' }
$cloneOverlay = @{}
Resolve-AndeslogBackupReplication 'true' $replicaArn $backupSettings $cloneOverlay $false
if (-not $cloneOverlay.enable_rds_backup_replication -or $cloneOverlay.aws_dr_region -cne 'us-west-2' -or $cloneOverlay.rds_replica_backup_retention_days -ne 7) { throw 'El clon debe conservar la configuración regional desde el estado.' }
$withMonitor = [pscustomobject]@{ enabled = $true; region = 'us-west-2'; retention_days = 7; kms_alias = 'alias/aws/rds'; monitor_enabled = $false; monitor_role_arn = 'arn:aws:iam::123456789012:role/LabRole' }
$cloneWithMonitor = @{}
Resolve-AndeslogBackupReplication 'true' $replicaArn $withMonitor $cloneWithMonitor $false
if ($cloneWithMonitor.rds_backup_monitor_enabled -ne $false -or $cloneWithMonitor.tailscale_ha_lambda_role_arn -cne $withMonitor.monitor_role_arn) { throw 'El clon debe conservar la pausa y el rol del monitor.' }
ExpectBlocked { Resolve-AndeslogBackupReplication 'true' $replicaArn $withMonitor @{ tailscale_ha_lambda_role_arn = 'arn:aws:iam::123456789012:role/other' } $false }
$newOverlay = @{}
Resolve-AndeslogBackupReplication 'false' '' $null $newOverlay $true
if (-not $newOverlay.enable_rds_backup_replication) { throw 'No se solicitó la réplica nueva.' }
ExpectBlocked { Resolve-AndeslogBackupReplication 'true' '' $backupSettings @{} $false }
ExpectBlocked { Resolve-AndeslogBackupReplication 'true' $replicaArn $null @{} $false }
ExpectBlocked { Resolve-AndeslogBackupReplication 'false' 'arn:backup' $null @{} $false }
ExpectBlocked { Resolve-AndeslogBackupReplication 'false' '' $null @{ enable_rds_backup_replication = $true } $false }
ExpectBlocked { Resolve-AndeslogBackupReplication 'true' $replicaArn $backupSettings @{ aws_dr_region = 'us-east-2' } $false }
Assert-AndeslogNoManagedRegionalBackup "aws_db_instance.main`naws_vpc.main" 'Destroy'
ExpectBlocked { Assert-AndeslogNoManagedRegionalBackup "aws_db_instance.main`naws_db_instance_automated_backups_replication.regional[0]" 'Destroy' }
Assert-AndeslogNoManagedRegionalBackup "aws_db_instance.main`naws_db_instance_automated_backups_replication.regional[0]" 'Destroy' 'true' $replicaArn
ExpectBlocked { Assert-AndeslogNoManagedRegionalBackup 'aws_db_instance.main' 'Destroy' 'true' $replicaArn }
ExpectBlocked { Assert-AndeslogRegionalExperimentNotAutomated @{ enable_dr_runtime_secret_replication = $true } }
ExpectBlocked { Assert-AndeslogRegionalExperimentNotAutomated @{ enable_dr_erp_compute = $true } }
ExpectBlocked { Assert-AndeslogRegionalExperimentNotAutomated @{ enable_dr_probe_network = $true } }
Assert-AndeslogExternalCredentials '' '' '' ''
Assert-AndeslogExternalCredentials $arn $lambda $arn $lambda
try { Assert-AndeslogExternalCredentials $arn $lambda '' '' ; throw 'Se esperaba bloqueo para secreto externo sin DR.' } catch {
    if ($_.Exception.Message -notmatch 'evitar cambiar credenciales') { throw }
}
Write-Host 'OK: la configuración DR faltante o contradictoria bloquea el despliegue.'
