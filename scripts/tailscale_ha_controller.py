"""Switch only the scoped Azure Files routes after a real SMB negotiation.

The controller runs outside the VPC and uses SSM to probe both routers. It
keeps a healthy current target to avoid flapping and never invents a route when
no router is healthy. No VPN or SMB credential is sent to the function.
"""

import ipaddress
import json
import logging
import os
from pathlib import Path
import re
import time

LOG = logging.getLogger(__name__)
LOG.setLevel(logging.INFO)
NAMESPACE = "AndesLog/TailscaleHA"
READY = "ANDESLOG_SMB_NEGOTIATE_OK"

PROBE = Path(__file__).with_name("tailscale_ha_probe.sh").read_text(encoding="utf-8")


def load_configuration(environ):
    files_ip = ipaddress.ip_address(environ["FILES_IP"])
    if files_ip not in ipaddress.ip_network("10.20.11.0/24"):
        raise ValueError("Unexpected Files endpoint")
    routers = json.loads(environ["ROUTERS"])
    tables = json.loads(environ["ROUTE_TABLES"])
    if set(routers) != {"a", "b"} or set(tables) != {"a", "b"}:
        raise ValueError("Exactly two routers and route tables are required")
    for key in ("a", "b"):
        if not re.fullmatch(r"i-[0-9a-f]{8,17}", routers[key]["instance"]):
            raise ValueError("Invalid instance identifier")
        if not re.fullmatch(r"eni-[0-9a-f]{8,17}", routers[key]["eni"]):
            raise ValueError("Invalid network interface")
        if not re.fullmatch(r"rtb-[0-9a-f]{8,17}", tables[key]):
            raise ValueError("Invalid route table")
    if routers["a"]["eni"] == routers["b"]["eni"] or tables["a"] == tables["b"]:
        raise ValueError("HA members must be distinct")
    return str(files_ip), routers, tables


def probe_routers(ssm, routers, files_ip, context, sleep=time.sleep, now=time.monotonic):
    command = PROBE.replace("__FILES_IP__", files_ip)
    pending = {}
    health = {"a": False, "b": False}
    for key, router in routers.items():
        try:
            result = ssm.send_command(
                InstanceIds=[router["instance"]],
                DocumentName="AWS-RunShellScript",
                Parameters={"commands": [command], "executionTimeout": ["20"]},
                TimeoutSeconds=30,
                Comment="AndesLog Tailscale HA scoped SMB probe",
            )
            pending[key] = result["Command"]["CommandId"]
        except ssm.exceptions.InvalidInstanceId:
            LOG.warning("Router %s is not available to SSM", key)
    # Reserve time for route changes and metrics after SSM polling.
    deadline = now() + 25
    while pending and now() < deadline and context.get_remaining_time_in_millis() > 12000:
        for key, command_id in list(pending.items()):
            try:
                result = ssm.get_command_invocation(CommandId=command_id, InstanceId=routers[key]["instance"])
            except ssm.exceptions.InvocationDoesNotExist:
                continue
            status = result["Status"]
            if status == "Success":
                health[key] = READY in result.get("StandardOutputContent", "").splitlines()
                del pending[key]
            elif status in {"Failed", "Cancelled", "TimedOut", "Cancelling"}:
                del pending[key]
        if pending:
            sleep(1)
    return health


def route_decisions(route_tables, routers, table_ids, files_ip, health):
    """Return safe route changes and count missing/unexpected paths."""
    by_id = {table["RouteTableId"]: table for table in route_tables}
    authorized = {router["eni"] for router in routers.values()}
    changes = []
    errors = 0
    destination = f"{files_ip}/32"
    for key in ("a", "b"):
        table = by_id.get(table_ids[key])
        matches = [] if table is None else [r for r in table.get("Routes", []) if r.get("DestinationCidrBlock") == destination]
        if len(matches) != 1:
            LOG.error("Expected scoped route is missing or ambiguous for table %s", key)
            errors += 1
            continue
        route = matches[0]
        current = route.get("NetworkInterfaceId")
        if current not in authorized and route.get("State") != "blackhole":
            LOG.error("Refusing to overwrite an unexpected active route for table %s", key)
            errors += 1
            continue
        if any(health[k] and routers[k]["eni"] == current for k in ("a", "b")) and route.get("State") == "active":
            continue
        candidates = [candidate for candidate in (key, "b" if key == "a" else "a") if health[candidate]]
        if not candidates:
            errors += 1
            continue
        changes.append((table_ids[key], destination, routers[candidates[0]]["eni"]))
    return changes, errors


def reconcile(ec2, ssm, cloudwatch, environ, context):
    files_ip, routers, tables = load_configuration(environ)
    health = probe_routers(ssm, routers, files_ip, context)
    response = ec2.describe_route_tables(RouteTableIds=list(tables.values()))
    changes, errors = route_decisions(response["RouteTables"], routers, tables, files_ip, health)
    for table_id, destination, interface_id in changes:
        result = ec2.replace_route(RouteTableId=table_id, DestinationCidrBlock=destination, NetworkInterfaceId=interface_id)
        if result.get("Return") is False:
            raise RuntimeError("AWS did not accept route replacement")
    cloudwatch.put_metric_data(
        Namespace=NAMESPACE,
        MetricData=[
            {"MetricName": "HealthyRouters", "Value": sum(health.values()), "Unit": "Count"},
            {"MetricName": "RouteErrors", "Value": errors, "Unit": "Count"},
        ],
    )
    LOG.info("health=%s changed=%s route_errors=%s", health, len(changes), errors)
    if errors:
        raise RuntimeError("One or more Files routes are not healthy or cannot be safely changed")
    return {"healthy_routers": sum(health.values()), "routes_changed": len(changes)}


def handler(event, context):
    import boto3
    from botocore.config import Config

    config = Config(connect_timeout=2, read_timeout=3, retries={"mode": "standard", "total_max_attempts": 2})
    session = boto3.Session()
    return reconcile(session.client("ec2", config=config), session.client("ssm", config=config), session.client("cloudwatch", config=config), os.environ, context)
