import json
import tempfile
import unittest
from pathlib import Path

try:
    from controller import p4ctl
except ImportError:                                           # PyYAML not installed
    p4ctl = None

from .helpers import FakeRunner, start_agent


@unittest.skipIf(p4ctl is None, "PyYAML is required: pip install -r controller/requirements.txt")
class ControllerTest(unittest.TestCase):
    AGENTS = {"host-a1": {"api": "http://x", "lan": "10.1.0.10"}, "host-b1": {"api": "http://y", "lan": "10.2.0.10"}}

    def test_resolve(self):
        out = p4ctl.resolve({"target": "@host-b1", "url": "http://@host-b1:8000/payload/10", "n": 3,
                             "l": ["@host-a1"]}, self.AGENTS)
        self.assertEqual(out, {"target": "10.2.0.10", "url": "http://10.2.0.10:8000/payload/10", "n": 3,
                               "l": ["10.1.0.10"]})
        with self.assertRaises(p4ctl.P4Error):
            p4ctl.resolve("@nobody", self.AGENTS)

    def test_impairment_state_tracking(self):
        s = {}
        p4ctl.apply_impair({"link": "core", "mtu": 1400}, s, skip=True)
        p4ctl.apply_impair({"link": "core", "netem": {"delay": "50ms", "loss": "1%"}}, s, skip=True)
        p4ctl.apply_impair({"link": "access-a", "mtu": 1300}, s, skip=True)
        self.assertEqual(s, {"core_mtu": 1400, "core_netem": "delay 50ms loss 1%", "access-a_mtu": 1300})
        p4ctl.apply_impair({"clear": True, "link": "core"}, s, skip=True)
        self.assertEqual(s, {"access-a_mtu": 1300})
        p4ctl.apply_impair("clear", s, skip=True)
        self.assertEqual(s, {})

    def test_bad_impair(self):
        for bad in ({"mtu": 1400}, {"link": "core"}, {"link": "core", "netem": {"colour": "red"}}, 5):
            with self.assertRaises(p4ctl.P4Error, msg=bad):
                p4ctl.apply_impair(bad, {}, skip=True)

    def test_check_rejects_bad_scenarios(self):
        for bad in ({}, {"steps": []}, {"steps": [{"job": {"agent": "nope", "type": "ping"}}]},
                    {"steps": [{"impair": "clear", "sleep": 1}]},
                    {"steps": [{"job": {"agent": "host-a1", "type": "ping", "params": {"target": "@ghost"}}}]}):
            with self.assertRaises(p4ctl.P4Error, msg=bad):
                p4ctl.check(bad, self.AGENTS)

    def test_run_writes_contract_records(self):
        server, base = start_agent({"ping": FakeRunner()})
        try:
            with tempfile.TemporaryDirectory() as tmp:
                tmp = Path(tmp)
                (tmp / "agents.yml").write_text(
                    f"agents:\n  host-a1: {{api: '{base}', lan: '10.1.0.10'}}\n  host-b1: {{api: '{base}', lan: '10.2.0.10'}}\n")
                (tmp / "demo.yml").write_text(
                    "steps:\n"
                    "  - job: {agent: host-a1, type: ping, params: {target: '@host-b1'}}\n"
                    "  - impair: {link: core, mtu: 1400}\n"
                    "  - job: {agent: host-a1, type: ping, repeat: 2, params: {target: '@host-b1'}}\n")
                code = p4ctl.main(["--agents", str(tmp / "agents.yml"), "run", str(tmp / "demo.yml"),
                                   "--results", str(tmp / "res"), "--run-id", "R1", "--skip-impair"])
                self.assertEqual(code, 0)
                lines = (tmp / "res" / "R1" / "demo.jsonl").read_text().splitlines()
                recs = [json.loads(line) for line in lines]
                self.assertEqual(len(recs), 3)
                self.assertTrue(all(r["run_id"] == "R1" and r["scenario"] == "demo" and r["status"] == "done"
                                    for r in recs))
                self.assertEqual(recs[0]["impairment"], {})
                self.assertEqual(recs[1]["impairment"], {"core_mtu": 1400})
                self.assertEqual(recs[0]["params"]["target"], "10.2.0.10")
                self.assertTrue((tmp / "res" / "R1" / "demo.lab.log").exists())
        finally:
            server.shutdown()

    def test_unreachable_agent_is_an_error_not_a_crash(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            (tmp / "agents.yml").write_text("agents:\n  host-a1: {api: 'http://127.0.0.1:1', lan: '10.1.0.10'}\n")
            self.assertEqual(p4ctl.main(["--agents", str(tmp / "agents.yml"), "health"]), 1)


if __name__ == "__main__":
    unittest.main()
