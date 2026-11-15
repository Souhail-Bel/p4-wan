"""http job: N GET requests (optionally concurrent) against a URL, e.g. another agent's /payload/{bytes}."""
import math
import threading
import time
import urllib.request
from urllib.parse import urlparse

from . import JobTimeout, common, num, timeout



def validate(params):
    p = common(params)
    url = p.get("url")
    parsed = urlparse(url) if isinstance(url, str) else None
    if not parsed or parsed.scheme not in ("http", "https") or not parsed.hostname:
        raise ValueError("url is required and must be an http:// or https:// URL")
    num(p, "requests", 20, 1, 10000, integer=True)
    num(p, "concurrency", 1, 1, 64, integer=True)
    timeout(p, 60)
    return p


def _fetch(url, limit_s):
    """Returns (ok, bytes, latency_ms). Any request-level error counts as a failed request."""
    t0 = time.perf_counter()
    try:
        with urllib.request.urlopen(url, timeout=limit_s) as resp:
            size = 0
            while chunk := resp.read(65536):
                size += len(chunk)
            ok = 200 <= resp.status < 300
    except Exception:
        return False, 0, None
    return ok, size, (time.perf_counter() - t0) * 1000


def _percentile(sorted_values, q):
    return sorted_values[min(len(sorted_values) - 1, math.ceil(q * len(sorted_values)) - 1)]


def run(p):
    deadline = time.monotonic() + p["timeout_s"]
    lock = threading.Lock()
    started, results = [0], []

    def worker():
        while True:
            with lock:
                if started[0] >= p["requests"] or time.monotonic() > deadline:
                    return
                started[0] += 1
            r = _fetch(p["url"], max(1.0, deadline - time.monotonic()))
            with lock:
                results.append(r)

    t0 = time.perf_counter()
    threads = [threading.Thread(target=worker) for _ in range(p["concurrency"])]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    duration = time.perf_counter() - t0
    if len(results) < p["requests"]:
        raise JobTimeout(f"only {len(results)} of {p['requests']} requests finished within {p['timeout_s']}s")

    good = [r for r in results if r[0]]
    latencies = sorted(r[2] for r in good)
    total = sum(r[1] for r in good)
    latency = ({"min": round(latencies[0], 1), "p50": round(_percentile(latencies, 0.5), 1),
                "p95": round(_percentile(latencies, 0.95), 1), "max": round(latencies[-1], 1)}
               if latencies else dict.fromkeys(("min", "p50", "p95", "max")))
    return {"requests": len(results), "ok": len(good), "failed": len(results) - len(good),
            "bytes_total": total, "duration_s": round(duration, 2),
            "throughput_mbps": round(total * 8 / duration / 1e6, 2), "latency_ms": latency}
