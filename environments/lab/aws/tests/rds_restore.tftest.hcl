mock_provider "aws" {
  alias           = "primary"
  override_during = plan
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
}
mock_provider "aws" {
  alias           = "secondary"
  override_during = plan
}
mock_provider "random" { override_during = plan }

variables {
  notification_email          = ""
  enable_intercloud_vpn       = false
  enable_tailscale_router     = false
  enable_tailscale_files_test = false
  enable_cloudfront           = false
}

override_data {
  target = data.aws_availability_zones.available
  values = { names = ["us-east-1a", "us-east-1b"], zone_ids = ["use1-az1", "use1-az2"] }
}
override_data {
  target = data.aws_caller_identity.current
  values = { account_id = "123456789012" }
}
override_data {
  target = data.aws_db_snapshot.erp_restore[0]
  values = {
    status            = "available"
    encrypted         = true
    engine            = "postgres"
    allocated_storage = 120
    db_snapshot_arn   = "arn:aws:rds:us-east-1:123456789012:snapshot:andeslog-test"
  }
}

run "new_database_is_protected_and_has_final_snapshot" {
  command   = plan
  providers = { aws = aws.primary, aws.dr = aws.secondary, random = random }
  assert {
    condition = (
      aws_db_instance.main.multi_az && aws_db_instance.main.storage_encrypted &&
      !aws_db_instance.main.publicly_accessible && !aws_db_instance.main.skip_final_snapshot &&
      aws_db_instance.main.manage_master_user_password
    )
    error_message = "RDS debe ser privado, cifrado y Multi-AZ, con snapshot final y secreto administrado."
  }
}

run "manual_snapshot_restores_main_database" {
  command   = plan
  providers = { aws = aws.primary, aws.dr = aws.secondary, random = random }
  variables {
    rds_restore_snapshot_identifier = "andeslog-test"
  }
  assert {
    condition = (
      aws_db_instance.main.snapshot_identifier == "andeslog-test" &&
      aws_db_instance.main.manage_master_user_password &&
      !aws_db_instance.main.publicly_accessible && aws_db_instance.main.multi_az &&
      aws_db_instance.main.max_allocated_storage == 144
    )
    error_message = "La base restaurada debe usar el snapshot elegido y conservar los controles de seguridad."
  }
}

run "unencrypted_snapshot_is_rejected" {
  command   = plan
  providers = { aws = aws.primary, aws.dr = aws.secondary, random = random }
  variables {
    rds_restore_snapshot_identifier = "andeslog-test"
  }
  override_data {
    target = data.aws_db_snapshot.erp_restore[0]
    values = {
      status            = "available"
      encrypted         = false
      engine            = "postgres"
      allocated_storage = 20
      db_snapshot_arn   = "arn:aws:rds:us-east-1:123456789012:snapshot:andeslog-test"
    }
  }
  expect_failures = [aws_db_instance.main]
}
