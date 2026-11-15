import unittest

from agent import payload
from agent.runners import JobTimeout, http


class HttpRunnerTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.server = payload.start(port=0, host="127.0.0.1")
        cls.base = f"http://127.0.0.1:{cls.server.server_address[1]}"

    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown()
        cls.server.server_close()

    def test_run_against_payload_server(self):
        p = http.validate({"url": f"{self.base}/payload/10000", "requests": 6, "concurrency": 2})
        r = http.run(p)
        self.assertEqual((r["requests"], r["ok"], r["failed"], r["bytes_total"]), (6, 6, 0, 60000))
        self.assertGreater(r["throughput_mbps"], 0)
        self.assertLessEqual(r["latency_ms"]["min"], r["latency_ms"]["p50"])
        self.assertLessEqual(r["latency_ms"]["p50"], r["latency_ms"]["max"])

    def test_http_errors_count_as_failed_requests(self):
        p = http.validate({"url": f"{self.base}/payload/999999999", "requests": 3})   # over 100 MB -> 400
        r = http.run(p)
        self.assertEqual((r["ok"], r["failed"]), (0, 3))
        self.assertIsNone(r["latency_ms"]["p50"])

    def test_unreachable_server_is_measured_not_failed(self):
        p = http.validate({"url": "http://127.0.0.1:1/payload/10", "requests": 2})
        self.assertEqual(http.run(p)["failed"], 2)

    def test_timeout(self):
        p = http.validate({"url": f"{self.base}/payload/10", "requests": 10, "timeout_s": 1})
        p["timeout_s"] = -1                                  # deadline already passed
        with self.assertRaises(JobTimeout):
            http.run(p)

    def test_validate(self):
        for bad in ({}, {"url": "ftp://x"}, {"url": "http://x", "requests": 0}, {"url": "http://x", "concurrency": 100}):
            with self.assertRaises(ValueError, msg=bad):
                http.validate(bad)

    def test_payload_limit_and_path(self):
        import urllib.error
        import urllib.request
        with self.assertRaises(urllib.error.HTTPError) as cm:
            urllib.request.urlopen(f"{self.base}/payload/104857601")
        self.assertEqual(cm.exception.code, 400)
        with self.assertRaises(urllib.error.HTTPError) as cm:
            urllib.request.urlopen(f"{self.base}/other")
        self.assertEqual(cm.exception.code, 404)


if __name__ == "__main__":
    unittest.main()
