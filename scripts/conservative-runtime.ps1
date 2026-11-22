#requires -Version 5.1

$script:AndeslogConservativeAllowed = @(
        'project','environment','owner','ttl_date','aws_region','aws_vpc_cidr','azure_vpc_cidr','azure_p2s_client_cidr',
        'admin_public_cidr','alb_ingress_cidr','azure_gateway_public_ips','ssh_public_key','existing_key_name',
        'web_instance_type','web_min_size','web_desired_capacity','web_max_size','web_instance_profile_name','enable_instance_refresh',
        'bootstrap_instance_enabled','rds_instance_class','rds_engine_version','rds_deletion_protection','rds_skip_final_snapshot',
        'rds_final_snapshot_identifier','rds_backup_retention_days','rds_external_master_secret_arn','rds_external_rotation_lambda_arn',
        'backup_retention_days','enable_aws_s3_backups','enable_s3_versioning','enable_temporary_nat','enable_intercloud_vpn',
        'enable_erp_integration','erp_image_tag','alb_certificate_arn','enable_cloudfront','enable_managed_erp_tls','erp_dns_name',
        'erp_route53_zone_id','external_erp_certificate_domain','external_erp_https_enabled','enable_traffic_manager_probe',
        'traffic_manager_probe_hostname','enable_tailscale_router','enable_tailscale_files_test','enable_tailscale_ha',
        'activate_tailscale_ha_routes','tailscale_ha_routers_verified','tailscale_files_private_ip','tailscale_ha_controller_enabled',
        'tailscale_ha_lambda_role_arn','waf_phase','waf_rate_limit','waf_logs_verified','waf_rules_reviewed',
        'enable_rds_backup_replication','rds_replica_backup_retention_days','rds_backup_monitor_enabled','aws_dr_region','aws_dr_kms_key_alias',
        'aws_dr_vpc_cidr','enable_aws_regional_dr','enable_dr_erp_compute','enable_dr_probe_network','enable_dr_runtime_secret_replication',
        'dr_alb_certificate_arn','dr_ecr_force_delete'
)

function Restore-AndeslogConservativeOverlay([string]$AwsRoot, [string]$OverlayPath) {
    if (Test-Path -LiteralPath $OverlayPath -PathType Leaf) { return }
    if (-not $env:TF_CLOUD_ORGANIZATION) { $env:TF_CLOUD_ORGANIZATION = 'AndesLog' }
    & terraform "-chdir=$AwsRoot" init -input=false -no-color | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo inicializar el estado AWS para recuperar la pausa.' }
    $old = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $raw = & terraform "-chdir=$AwsRoot" output -json conservative_runtime_settings 2>$null
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $old }
    if ($code -ne 0) { throw 'El estado no contiene configuración recuperable; usa el equipo original o actualiza el estado antes de reintentar.' }
    $settings = ($raw | Out-String) | ConvertFrom-Json -ErrorAction Stop
    $overlay = @{}
    foreach ($property in $settings.PSObject.Properties) {
        if ($property.Name -notin $script:AndeslogConservativeAllowed) { throw 'El estado contiene una preferencia de pausa no reconocida; no se creó un overlay.' }
        $overlay[$property.Name] = $property.Value
    }
    foreach ($key in $script:AndeslogConservativeAllowed) {
        if (-not $overlay.ContainsKey($key)) { throw 'La configuración recuperada está incompleta; no se creó un overlay.' }
    }
    if ($overlay['project'] -cne 'andeslog' -or $overlay['environment'] -cne 'lab' -or
        $overlay['aws_region'] -cne 'us-east-1' -or $overlay['external_erp_https_enabled'] -ne $true -or
        $overlay['enable_tailscale_router'] -ne $true -or $overlay['external_erp_certificate_domain'] -notmatch '^[a-z0-9.-]+$' -or
        $overlay['erp_image_tag'] -notmatch '^img-[A-Za-z0-9_.-]+$') {
        throw 'La configuración recuperada no coincide con el laboratorio conservado.'
    }
    [IO.File]::WriteAllText($OverlayPath, ($overlay | ConvertTo-Json -Depth 30), (New-Object Text.UTF8Encoding $false))
    Write-Host '[AndesLog] Configuración no secreta de pausa recuperada del estado HCP.'
}
