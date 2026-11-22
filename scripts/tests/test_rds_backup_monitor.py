import importlib.util
from datetime import datetime, timedelta, timezone
from pathlib import Path
import unittest


path = Path(__file__).resolve().parents[1] / "rds_backup_monitor.py"
spec = importlib.util.spec_from_file_location("rds_backup_monitor", path)
monitor = importlib.util.module_from_spec(spec)
spec.loader.exec_module(monitor)


class BackupRecoveryAgeTest(unittest.TestCase):
    def setUp(self):
        self.now = datetime(2026, 11, 16, 1, 30, tzinfo=timezone.utc)
        self.arn = "arn:aws:rds:us-west-2:123456789012:auto-backup:ab-test"
        self.backup = {"DBInstanceAutomatedBackupsArn": self.arn, "Status": "replicating", "RestoreWindow": {"LatestTime": self.now - timedelta(minutes=8)}}

    def test_reports_age_of_recovery_point(self):
        self.assertEqual(monitor.recovery_age({"DBInstanceAutomatedBackups": [self.backup]}, self.arn, self.now), 480)

    def test_missing_recovery_point_fails_closed(self):
        self.backup["RestoreWindow"] = {}
        with self.assertRaises(ValueError):
            monitor.recovery_age({"DBInstanceAutomatedBackups": [self.backup]}, self.arn, self.now)

    def test_stopped_replication_fails_closed(self):
        self.backup["Status"] = "retained"
        with self.assertRaises(ValueError):
            monitor.recovery_age({"DBInstanceAutomatedBackups": [self.backup]}, self.arn, self.now)

    def test_wrong_backup_is_rejected(self):
        with self.assertRaises(ValueError):
            monitor.recovery_age({"DBInstanceAutomatedBackups": [self.backup]}, "another", self.now)

    def test_future_timestamp_is_rejected(self):
        self.backup["RestoreWindow"]["LatestTime"] = self.now + timedelta(minutes=2)
        with self.assertRaises(ValueError):
            monitor.recovery_age({"DBInstanceAutomatedBackups": [self.backup]}, self.arn, self.now)


if __name__ == "__main__":
    unittest.main()
