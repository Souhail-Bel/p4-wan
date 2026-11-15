import unittest

from .helpers import FakeRunner, call, start_agent, wait_for


class ApiTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.server, cls.base = start_agent({"fake": FakeRunner(), "bad": FakeRunner(fail=True)})

    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown()

    def test_health(self):
        status, body = call(self.base, "GET", "/health")
        self.assertEqual(status, 200)
        self.assertEqual((body["status"], body["agent"], body["api_version"]), ("ok", "host-a1", "1"))
        self.assertEqual(set(body["tools"]), {"ping", "iperf3", "http"})

    def test_job_lifecycle_matches_contract(self):
        status, body = call(self.base, "POST", "/jobs", {"type": "fake", "params": {"x": 1}})
        self.assertEqual(status, 202)
        job = wait_for(self.base, body["job_id"])
        self.assertEqual(list(job), ["job_id", "agent", "type", "status", "started_at",
                                     "finished_at", "params", "result", "error"])
        self.assertEqual((job["status"], job["result"], job["error"]), ("done", {"echo": {"x": 1}}, None))
        self.assertRegex(job["started_at"], r"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$")

    def test_failed_job(self):
        _, body = call(self.base, "POST", "/jobs", {"type": "bad", "params": {}})
        job = wait_for(self.base, body["job_id"])
        self.assertEqual((job["status"], job["error"]), ("failed", "boom"))

    def test_errors(self):
        self.assertEqual(call(self.base, "GET", "/jobs/nope")[0], 404)
        self.assertEqual(call(self.base, "GET", "/elsewhere")[0], 404)
        self.assertEqual(call(self.base, "POST", "/jobs", {"type": "unknown"})[0], 400)
        self.assertEqual(call(self.base, "POST", "/jobs", {"params": {}})[0], 400)
        self.assertEqual(call(self.base, "POST", "/jobs", {"type": "fake", "params": "x"})[0], 400)
        status, body = call(self.base, "POST", "/jobs", {"type": "unknown"})
        self.assertIn("error", body)


class QueueTest(unittest.TestCase):
    def test_queue_full_returns_429(self):
        server, base = start_agent({"slow": FakeRunner(delay=1.0)})
        try:
            _, first = call(base, "POST", "/jobs", {"type": "slow"})
            wait_for(base, first["job_id"], states=("running",))
            for _ in range(10):                      # 10 waiting jobs are accepted
                self.assertEqual(call(base, "POST", "/jobs", {"type": "slow"})[0], 202)
            status, body = call(base, "POST", "/jobs", {"type": "slow"})
            self.assertEqual(status, 429)
            self.assertIn("error", body)
        finally:
            server.shutdown()


if __name__ == "__main__":
    unittest.main()
