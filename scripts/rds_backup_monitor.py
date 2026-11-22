"""Report the age of the latest cross-region RDS recovery point to CloudWatch."""

import json
import os
from datetime import datetime, timezone


def recovery_age(response, backup_arn, now):
    """Fail closed when replication or the recovery window cannot be verified."""
    backups = response.get("DBInstanceAutomatedBackups", [])
    if len(backups) != 1:
        raise ValueError("Expected exactly one regional backup")
    backup = backups[0]
    latest = backup.get("RestoreWindow", {}).get("LatestTime")
    if backup.get("DBInstanceAutomatedBackupsArn") != backup_arn or backup.get("Status", "").lower() != "replicating":
        raise ValueError("Regional backup is not replicating")
    if not isinstance(latest, datetime) or latest.tzinfo is None or now.tzinfo is None:
        raise ValueError("Regional restore point is unavailable")
    age = (now.astimezone(timezone.utc) - latest.astimezone(timezone.utc)).total_seconds()
    if age < -60:
        raise ValueError("Regional restore point is unexpectedly in the future")
    return max(0, age)


def handler(event, context):
    import boto3
    from botocore.config import Config

    backup_arn = os.environ["BACKUP_ARN"]
    destination = os.environ["BACKUP_REGION"]
    database = os.environ["DATABASE_ID"]
    client = boto3.client("rds", region_name=destination, config=Config(connect_timeout=2, read_timeout=4, retries={"mode": "standard", "total_max_attempts": 2}))
    response = client.describe_db_instance_automated_backups(DBInstanceAutomatedBackupsArn=backup_arn)
    now = datetime.now(timezone.utc)
    age = recovery_age(response, backup_arn, now)
    metric = {
        "_aws": {
            "Timestamp": int(now.timestamp() * 1000),
            "CloudWatchMetrics": [{
                "Namespace": "AndesLog/BackupDR",
                "Dimensions": [["Database", "Destination"]],
                "Metrics": [{"Name": "RestorePointAgeSeconds", "Unit": "Seconds"}],
            }],
        },
        "Database": database,
        "Destination": destination,
        "RestorePointAgeSeconds": age,
    }
    print(json.dumps(metric, separators=(",", ":")))
    return {"restore_point_age_seconds": age}
