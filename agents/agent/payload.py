"""GET /payload/{bytes} on port 8000: a test target for the http job (up to 100 MB)."""
import json
import os
import re
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

MAX_BYTES = 100 * 1024 * 1024
CHUNK = b"\0" * 65536


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        pass

    def _error(self, status, message):
        data = json.dumps({"error": message}).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        m = re.fullmatch(r"/payload/(\d{1,12})", self.path)
        if not m:
            return self._error(404, "use /payload/{bytes}")
        size = int(m[1])
        if size > MAX_BYTES:
            return self._error(400, f"payload is limited to {MAX_BYTES} bytes")
        self.send_response(200)
        self.send_header("Content-Type", "application/octet-stream")
        self.send_header("Content-Length", str(size))
        self.end_headers()
        try:
            left = size
            while left:
                n = min(left, len(CHUNK))
                self.wfile.write(CHUNK[:n])
                left -= n
        except (BrokenPipeError, ConnectionResetError):
            pass                                   # client gave up (timeout, test ended)


def start(port=None, host="0.0.0.0"):
    port = int(os.environ.get("PAYLOAD_PORT", "8000")) if port is None else port
    server = ThreadingHTTPServer((host, port), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server
