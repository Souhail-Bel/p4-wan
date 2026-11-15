import unittest

from agent.runners import ping

OK = """PING 10.2.0.10 (10.2.0.10) 56(84) bytes of data.
64 bytes from 10.2.0.10: icmp_seq=1 ttl=62 time=1.10 ms
64 bytes from 10.2.0.10: icmp_seq=2 ttl=62 time=1.70 ms

--- 10.2.0.10 ping statistics ---
10 packets transmitted, 10 received, 0% packet loss, time 1804ms
rtt min/avg/max/mdev = 1.100/1.400/2.000/0.300 ms
"""

FRAG_NEEDED = """PING 10.2.0.10 (10.2.0.10) 1472(1500) bytes of data.
From 10.0.0.1 icmp_seq=1 Frag needed and DF set (mtu = 1400)
From 10.0.0.1 icmp_seq=2 Frag needed and DF set (mtu = 1400)

--- 10.2.0.10 ping statistics ---
2 packets transmitted, 0 received, +2 errors, 100% packet loss, time 201ms
"""

LOCAL_TOO_LONG = """PING 10.2.0.10 (10.2.0.10) 1472(1500) bytes of data.
ping: local error: message too long, mtu=1400
ping: local error: message too long, mtu=1400

--- 10.2.0.10 ping statistics ---
2 packets transmitted, 0 received, +2 errors, 100% packet loss, time 1ms
"""


class ParseTest(unittest.TestCase):
    def test_normal(self):
        r = ping.parse(OK)
        self.assertEqual((r["sent"], r["received"], r["loss_pct"]), (10, 10, 0.0))
        self.assertEqual(r["rtt_ms"], {"min": 1.1, "avg": 1.4, "max": 2.0, "mdev": 0.3})
        self.assertEqual(r["icmp_errors"], [])

    def test_frag_needed_is_total_loss_not_failure(self):
        r = ping.parse(FRAG_NEEDED)
        self.assertEqual((r["received"], r["loss_pct"]), (0, 100.0))
        self.assertEqual(r["rtt_ms"]["avg"], None)
        self.assertEqual(r["icmp_errors"], ["From 10.0.0.1 Frag needed and DF set (mtu = 1400)"])

    def test_local_message_too_long(self):
        r = ping.parse(LOCAL_TOO_LONG)
        self.assertEqual(r["icmp_errors"], ["ping: local error: message too long, mtu=1400"])

    def test_no_summary(self):
        self.assertIsNone(ping.parse("ping: connect: Network is unreachable"))


class ValidateTest(unittest.TestCase):
    def test_defaults(self):
        p = ping.validate({"target": "10.2.0.10"})
        self.assertEqual((p["count"], p["interval_s"], p["size"], p["df"], p["timeout_s"]),
                         (10, 0.2, 56, False, 60))

    def test_bad_values(self):
        for bad in ({}, {"target": "not-an-ip"}, {"target": "10.2.0.10", "count": 0},
                    {"target": "10.2.0.10", "df": "yes"}, {"target": "10.2.0.10", "size": -1}):
            with self.assertRaises(ValueError, msg=bad):
                ping.validate(bad)
        with self.assertRaises(ValueError):
            ping.validate("nope")


if __name__ == "__main__":
    unittest.main()
