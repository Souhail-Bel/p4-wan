"""HTTP API of the agent (docs/agent-contract.md): /health, POST /jobs, GET /jobs/{id}."""
import json
import os
import re
import shutil
import socket
import subprocess
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from . import payload
from .jobs import JobManager, QueueFull

API_VERSION = "1"
IPERF3_PORT = 5201


def make_server(agent_name, port, manager=None, host="0.0.0.0"):
    manager = manager or JobManager(agent_name)

    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, fmt, *args):
            pass

        def _send(self, status, body):
            data = json.dumps(body).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def do_GET(self):
            if self.path == "/health":
                tools = {"ping": shutil.which("ping") is not None,
                         "iperf3": shutil.which("iperf3") is not None,
                         "http": "http" in manager.registry}
                return self._send(200, {"status": "ok", "agent": agent_name,
                                        "api_version": API_VERSION, "tools": tools})
            m = re.fullmatch(r"/jobs/([A-Za-z0-9]+)", self.path)
            if m:
                job = manager.get(m[1])
                if job is None:
                    return self._send(404, {"error": f"unknown job '{m[1]}'"})
                return self._send(200, job)
            self._send(404, {"error": "not found"})

        def do_POST(self):
            if self.path != "/jobs":
                return self._send(404, {"error": "not found"})
            length = int(self.headers.get("Content-Length") or 0)
            try:
                body = json.loads(self.rfile.read(length) or b"{}")
            except ValueError:
                return self._send(400, {"error": "body must be valid JSON"})
            if not isinstance(body, dict) or not isinstance(body.get("type"), str):
                return self._send(400, {"error": "body must be {\"type\": ..., \"params\": {...}}"})
            try:
                job_id = manager.submit(body["type"], body.get("params", {}))
            except ValueError as e:
                return self._send(400, {"error": str(e)})
            except QueueFull:
                return self._send(429, {"error": "queue full (10 jobs waiting)"})
            self._send(202, {"job_id": job_id})

    return ThreadingHTTPServer((host, port), Handler)


def start_iperf3_server():
    """The contract says every agent keeps an iperf3 server (TCP+UDP) on 5201."""
    if shutil.which("iperf3"):
        subprocess.Popen(["iperf3", "-s", "-p", str(IPERF3_PORT)],
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def main():
    name = os.environ.get("AGENT_NAME", socket.gethostname())
    port = int(os.environ.get("AGENT_PORT", "8080"))
    start_iperf3_server()
    payload.start()
    server = make_server(name, port)
    print(f"agent {name} listening on :{port}", flush=True)
    server.serve_forever()
