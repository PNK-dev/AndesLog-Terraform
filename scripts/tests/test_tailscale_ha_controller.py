import importlib.util
import json
from pathlib import Path
import unittest


path = Path(__file__).resolve().parents[1] / "tailscale_ha_controller.py"
spec = importlib.util.spec_from_file_location("tailscale_ha_controller", path)
controller = importlib.util.module_from_spec(spec)
spec.loader.exec_module(controller)


class RouteDecisionsTest(unittest.TestCase):
    def setUp(self):
        self.routers = {
            "a": {"instance": "i-aaaaaaaa", "eni": "eni-aaaaaaaa"},
            "b": {"instance": "i-bbbbbbbb", "eni": "eni-bbbbbbbb"},
        }
        self.tables = {"a": "rtb-aaaaaaaa", "b": "rtb-bbbbbbbb"}
        self.destination = "10.20.11.4"

    def table(self, key, eni, state="active"):
        return {"RouteTableId": self.tables[key], "Routes": [{"DestinationCidrBlock": self.destination + "/32", "NetworkInterfaceId": eni, "State": state}]}

    def decide(self, tables, health):
        return controller.route_decisions(tables, self.routers, self.tables, self.destination, health)

    def test_keeps_healthy_current_target(self):
        tables = [self.table("a", "eni-bbbbbbbb"), self.table("b", "eni-bbbbbbbb")]
        self.assertEqual(self.decide(tables, {"a": True, "b": True}), ([], 0))

    def test_fails_over_only_unhealthy_router(self):
        tables = [self.table("a", "eni-aaaaaaaa"), self.table("b", "eni-bbbbbbbb")]
        changes, errors = self.decide(tables, {"a": False, "b": True})
        self.assertEqual(changes, [("rtb-aaaaaaaa", "10.20.11.4/32", "eni-bbbbbbbb")])
        self.assertEqual(errors, 0)

    def test_does_not_change_routes_when_both_are_down(self):
        tables = [self.table("a", "eni-aaaaaaaa"), self.table("b", "eni-bbbbbbbb")]
        self.assertEqual(self.decide(tables, {"a": False, "b": False}), ([], 2))

    def test_will_not_overwrite_unexpected_active_target(self):
        tables = [self.table("a", "eni-cccccccc"), self.table("b", "eni-bbbbbbbb")]
        self.assertEqual(self.decide(tables, {"a": True, "b": True}), ([], 1))

    def test_recovers_a_blackhole_using_a_healthy_router(self):
        tables = [self.table("a", "eni-cccccccc", "blackhole"), self.table("b", "eni-bbbbbbbb")]
        changes, errors = self.decide(tables, {"a": True, "b": True})
        self.assertEqual(changes, [("rtb-aaaaaaaa", "10.20.11.4/32", "eni-aaaaaaaa")])
        self.assertEqual(errors, 0)

    def test_rejects_endpoint_outside_files_subnet(self):
        env = {"FILES_IP": "10.20.12.4", "ROUTERS": json.dumps(self.routers), "ROUTE_TABLES": json.dumps(self.tables)}
        with self.assertRaises(ValueError):
            controller.load_configuration(env)

    def test_probe_uses_supported_ssm_timeout_and_independent_instances(self):
        class Exceptions:
            class InvalidInstanceId(Exception):
                pass

            class InvocationDoesNotExist(Exception):
                pass

        class FakeSsm:
            exceptions = Exceptions

            def __init__(self):
                self.requests = []

            def send_command(self, **request):
                self.requests.append(request)
                if request["InstanceIds"] == ["i-bbbbbbbb"]:
                    raise Exceptions.InvalidInstanceId()
                return {"Command": {"CommandId": "test-command"}}

            def get_command_invocation(self, **request):
                return {"Status": "Success", "StandardOutputContent": controller.READY + "\n"}

        class Context:
            def get_remaining_time_in_millis(self):
                return 40000

        ssm = FakeSsm()
        result = controller.probe_routers(ssm, self.routers, self.destination, Context())
        self.assertEqual(result, {"a": True, "b": False})
        self.assertEqual(len(ssm.requests), 2)
        self.assertTrue(all(request["TimeoutSeconds"] >= 30 for request in ssm.requests))
        self.assertTrue(all(len(request["InstanceIds"]) == 1 for request in ssm.requests))

    def test_missing_route_is_not_created(self):
        tables = [self.table("b", "eni-bbbbbbbb")]
        self.assertEqual(self.decide(tables, {"a": True, "b": True}), ([], 1))


if __name__ == "__main__":
    unittest.main()
