import json
import threading
import time
import urllib.error
import urllib.request

from agent.jobs import JobManager
from agent.server import make_server


class FakeRunner:
    """Stands in for a real runner (ping, ...) so API tests need no network tools."""

    def __init__(self, delay=0.0, fail=False):
        self.delay, self.fail = delay, fail

    def validate(self, params):
        if not isinstance(params, dict):
            raise ValueError("params must be an object")
        return dict(params)

    def run(self, params):
        from agent.runners import JobFailed
        time.sleep(self.delay)
        if self.fail:
            raise JobFailed("boom")
        return {"echo": params}


def start_agent(registry, name="host-a1"):
    server = make_server(name, 0, JobManager(name, registry), host="127.0.0.1")
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server, f"http://127.0.0.1:{server.server_address[1]}"


def call(base, method, path, body=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(base + path, data=data, method=method,
                                 headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=10) as r:
            return r.status, json.load(r)
    except urllib.error.HTTPError as e:
        return e.code, json.load(e)


def wait_for(base, job_id, states=("done", "failed", "timeout"), timeout=10):
    end = time.time() + timeout
    while time.time() < end:
        _, job = call(base, "GET", f"/jobs/{job_id}")
        if job["status"] in states:
            return job
        time.sleep(0.05)
    raise AssertionError(f"job {job_id} did not reach {states}")
