import json
import unittest

from agent.runners import JobFailed, iperf3

CPU = {"host_total": 12.0, "remote_total": 9.5}
TCP = {"end": {"sum_sent": {"retransmits": 3, "bits_per_second": 95e6},
               "sum_received": {"bits_per_second": 94.1e6}, "cpu_utilization_percent": CPU}}
UDP = {"end": {"sum": {"bits_per_second": 50e6, "jitter_ms": 0.2, "lost_percent": 2.0, "packets": 1000},
               "cpu_utilization_percent": CPU}}


class ParseTest(unittest.TestCase):
    def test_tcp(self):
        r = iperf3.parse(json.dumps(TCP), "tcp")
        self.assertEqual((r["goodput_mbps"], r["retransmits"], r["cpu_local_pct"], r["cpu_remote_pct"]),
                         (94.1, 3, 12.0, 9.5))
        self.assertIsNone(r["jitter_ms"])
        self.assertIsNone(r["loss_pct"])

    def test_udp(self):
        r = iperf3.parse(json.dumps(UDP), "udp")
        self.assertEqual((r["goodput_mbps"], r["loss_pct"], r["jitter_ms"]), (49.0, 2.0, 0.2))
        self.assertIsNone(r["retransmits"])

    def test_error_and_garbage(self):
        with self.assertRaises(JobFailed):
            iperf3.parse(json.dumps({"error": "unable to connect to server"}), "tcp")
        with self.assertRaises(JobFailed):
            iperf3.parse("not json", "tcp")
        with self.assertRaises(JobFailed):
            iperf3.parse(json.dumps({"end": {}}), "tcp")


class CommandTest(unittest.TestCase):
    def test_udp_unlimited_by_default(self):
        cmd = iperf3.build_cmd(iperf3.validate({"target": "10.2.0.10", "protocol": "udp"}))
        self.assertEqual(cmd[cmd.index("-b") + 1], "0")
        self.assertIn("-u", cmd)

    def test_tcp_mss_and_reverse(self):
        cmd = iperf3.build_cmd(iperf3.validate({"target": "10.2.0.10", "mss": 1360, "reverse": True}))
        self.assertEqual(cmd[cmd.index("-M") + 1], "1360")
        self.assertIn("-R", cmd)

    def test_timeout_grows_with_duration(self):
        self.assertEqual(iperf3.validate({"target": "10.2.0.10"})["timeout_s"], 60)
        self.assertEqual(iperf3.validate({"target": "10.2.0.10", "duration_s": 120})["timeout_s"], 150)

    def test_protocol_specific_params_are_rejected(self):
        with self.assertRaises(ValueError):
            iperf3.validate({"target": "10.2.0.10", "protocol": "udp", "mss": 1400})
        with self.assertRaises(ValueError):
            iperf3.validate({"target": "10.2.0.10", "bitrate_mbps": 10})
        with self.assertRaises(ValueError):
            iperf3.validate({"target": "10.2.0.10", "protocol": "sctp"})


if __name__ == "__main__":
    unittest.main()
