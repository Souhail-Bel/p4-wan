# Agent API contract (v1)

Agents run on `host-a1` and `host-b1`. The controller runs on the lab host and calls them over the management network (see [addressing.md](addressing.md)). Any language can implement this contract.

## Roles

| Component | Does | Does not |
|---|---|---|
| Agent | Runs one test at a time on its host, returns JSON | Change routers, MTU or Netem |
| Controller | Starts jobs, polls results, applies lab impairments by calling `wan/scripts/set-mtu.sh` and `set-netem.sh`, stores results | Run tests itself |

## Conventions

- Transport: HTTP/1.1 and JSON, port **8080**, no authentication (isolated lab network).
- Environment: `AGENT_NAME` (for example `host-a1`), `AGENT_PORT` (default 8080).
- Units: milliseconds (`_ms`), megabits per second (`_mbps`), percent (`_pct`), seconds (`_s`).
- Timestamps: UTC, ISO 8601.
- Controller always targets agents by management address. Test traffic targets the other site's LAN address (for example `10.2.0.10`).
- Errors: `{"error": "message"}` with status 400 (bad parameters), 404 (unknown job) or 429 (queue full).

## Endpoints

### `GET /health`

```json
{"status": "ok", "agent": "host-a1", "api_version": "1",
 "tools": {"ping": true, "iperf3": true, "http": true}}
```

### `POST /jobs`

Request: `{"type": "ping|iperf3|http", "params": {...}}`
Response `202`: `{"job_id": "3f2a9c"}`

The agent runs one job at a time. Extra jobs wait in a FIFO queue of up to 10, after which it answers 429.

### `GET /jobs/{job_id}`

```json
{
  "job_id": "3f2a9c",
  "agent": "host-a1",
  "type": "ping",
  "status": "done",
  "started_at": "2026-11-15T10:00:00Z",
  "finished_at": "2026-11-15T10:00:03Z",
  "params": {},
  "result": {},
  "error": null
}
```

`status` is `queued`, `running`, `done`, `failed` or `timeout`.
`failed` means the agent could not run the test (missing tool, invalid target). A test that runs but measures total loss is `done` with `loss_pct: 100`.

All job types accept `timeout_s` (default 60).

## Job types

### `ping`

| Param | Default | Notes |
|---|---|---|
| `target` | required | IP address |
| `count` | 10 | |
| `interval_s` | 0.2 | |
| `size` | 56 | ICMP payload bytes |
| `df` | false | Set the Don't Fragment bit, used for PMTUD tests |

Result:

```json
{"sent": 10, "received": 10, "loss_pct": 0.0,
 "rtt_ms": {"min": 1.1, "avg": 1.4, "max": 2.0, "mdev": 0.3},
 "icmp_errors": []}
```

`icmp_errors` holds messages such as `message too long, mtu=1400`.

### `iperf3`

The target agent keeps an iperf3 server running on port 5201 (TCP and UDP). One test at a time per server, so the controller runs iperf3 jobs sequentially.

| Param | Default | Notes |
|---|---|---|
| `target` | required | IP address |
| `protocol` | `tcp` | `tcp` or `udp` |
| `duration_s` | 10 | |
| `parallel` | 1 | Parallel streams |
| `bitrate_mbps` | unlimited | UDP only |
| `mss` | unset | TCP maximum segment size in bytes |
| `reverse` | false | Target sends instead of the agent |

Result (measured at the receiver):

```json
{"goodput_mbps": 94.1, "retransmits": 3, "jitter_ms": null, "loss_pct": null,
 "cpu_local_pct": 12.0, "cpu_remote_pct": 9.5}
```

`retransmits` is TCP only. `jitter_ms` and `loss_pct` are UDP only.

### `http`

Every agent also serves `GET /payload/{bytes}` on port 8000 (up to 100 MB) as a test target.

| Param | Default | Notes |
|---|---|---|
| `url` | required | For example `http://10.2.0.10:8000/payload/1000000` |
| `requests` | 20 | |
| `concurrency` | 1 | |

Result:

```json
{"requests": 20, "ok": 20, "failed": 0, "bytes_total": 20000000,
 "duration_s": 2.4, "throughput_mbps": 66.7,
 "latency_ms": {"min": 80.0, "p50": 118.0, "p95": 160.0, "max": 171.0}}
```

## Lab scripts the controller calls

Run from the repository root. Each exits 0 on success, and non-zero with a message on stderr otherwise. `<link>` is `access-a`, `core` or `access-b`. The scripts use `docker exec`, so the controller's user needs Docker access.

| Command | Effect |
|---|---|
| `wan/scripts/set-mtu.sh <link> <mtu>` | Sets the MTU on both ends of the link |
| `wan/scripts/set-netem.sh <link> [delay=50ms] [jitter=10ms] [loss=1%] [rate=100mbit]` | Replaces the link's Netem settings (at least one option required) |
| `wan/scripts/clear-impairments.sh [link]` | Removes Netem and restores MTU 1500 (all links when no link is given) |
| `wan/scripts/show-impairments.sh` | Prints MTU and Netem per link end, for logs |

## Controller output

For each job the controller stores the job record above plus three fields, so results can be grouped by test condition when plotting:

| Field | Meaning |
|---|---|
| `run_id` | Timestamp of the controller run |
| `scenario` | Name of the scenario file |
| `impairment` | Lab state at that moment, for example `{"core_mtu": 1400, "netem": "delay 50ms loss 1%"}` |

Records are written one per line (JSON Lines) to `results/<run_id>/<scenario>.jsonl`.
