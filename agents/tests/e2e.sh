#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "$SCRIPT_DIR/../.." && pwd)"
PYTHON="${PYTHON:-python3}"
RESULTS_DIR="${RESULTS_DIR:-$REPO_ROOT/results}"
RUN_ID="e2e-$(date -u +%Y%m%dT%H%M%SZ)-$$"

cd "$REPO_ROOT"

if ! command -v "$PYTHON" >/dev/null 2>&1; then
    echo "e2e: Python executable not found: $PYTHON" >&2
    exit 1
fi

echo "Enabling baseline routes for cross-site tests..."
make baseline

echo "Checking agent health..."
"$PYTHON" agents/controller/p4ctl.py health

echo "Running baseline scenario..."
"$PYTHON" agents/controller/p4ctl.py run \
    agents/scenarios/baseline.yml \
    --results "$RESULTS_DIR" \
    --run-id "$RUN_ID"

"$PYTHON" - "$RESULTS_DIR/$RUN_ID/baseline.jsonl" <<'PY'
import json
import sys
from pathlib import Path

path = Path(sys.argv[1])
with path.open() as results_file:
    jobs = [json.loads(line) for line in results_file if line.strip()]

expected = {"ping": 2, "iperf3": 2, "http": 1}
actual = {kind: sum(job["type"] == kind for job in jobs) for kind in expected}
if len(jobs) != sum(expected.values()) or actual != expected:
    raise SystemExit(f"e2e: expected job counts {expected}, got {actual}")

errors = []
for job in jobs:
    kind = job["type"]
    result = job.get("result") or {}
    if job["status"] != "done":
        errors.append(f"{job['agent']} {kind}: status is {job['status']}")
    elif kind == "ping" and result.get("received", 0) < 1:
        errors.append(f"{job['agent']} ping: no replies received")
    elif kind == "iperf3" and (result.get("goodput_mbps") or 0) <= 0:
        errors.append(f"{job['agent']} iperf3: no throughput measured")
    elif kind == "http" and (
        result.get("failed") != 0 or result.get("ok") != result.get("requests")
    ):
        errors.append(
            f"{job['agent']} HTTP: {result.get('ok')}/{result.get('requests')} "
            f"requests succeeded"
        )

if errors:
    raise SystemExit("e2e failed:\n  " + "\n  ".join(errors))

print(f"e2e passed: {len(jobs)} jobs; ping, iperf3 and HTTP succeeded.")
print(f"Results: {path}")
PY
