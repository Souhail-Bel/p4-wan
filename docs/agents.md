# agents/

Agent service and controller for the test campaigns. API: `docs/agent-contract.md`.

| Path | Content |
|---|---|
| `agent/` | Agent service (Python standard library only): HTTP API, job queue, `ping` / `iperf3` / `http` runners, payload server (port 8000) |
| `controller/p4ctl.py` | Controller CLI: runs a scenario, applies impairments, stores JSON Lines results |
| `controller/agents.yml` | Management and LAN address of each agent (**fill in from `docs/addressing.md`**) |
| `scenarios/*.yml` | `baseline`, `mtu-pmtud`, `tunnel-limits`, `degradation` |
| `tests/` | Unit and API tests (no network tools needed) |
| `Dockerfile` | `FROM p4-host`; runs the agent API, payload server and iperf3 server |

## Tests

    cd agents
    pip install -r controller/requirements.txt     # PyYAML, for the controller tests
    python3 -m unittest discover -s tests -t .

## Build and run the lab

From the repository root, build all images and deploy the lab:

    make build
    make up

The host nodes use the `p4-agent` image and start their agent services automatically.
If the lab is already deployed, redeploy it after rebuilding the images:

    make down
    make up

Enable the reference route so the sites can reach each other, then check agent health:

    make baseline
    python3 agents/controller/p4ctl.py health

Health should report `ping`, `iperf3` and `http` as `true`. If health succeeds, run:

    python3 agents/controller/p4ctl.py run agents/scenarios/baseline.yml

Results: `results/<run_id>/<scenario>.jsonl` (one job per line) and `<scenario>.lab.log`.
The controller requires PyYAML; install it with `python3 -m pip install -r agents/controller/requirements.txt`.

The agent unit and API tests do not require a running lab:

    cd agents
    python3 -m unittest discover -s tests -t .

For a live end-to-end test, deploy the lab first with `make up`, then run from any
directory:

    bash agents/tests/e2e.sh

The script enables the baseline reference routes, checks both agent health endpoints,
runs the baseline scenario, and verifies that ping replies, iperf3 throughput, and all
HTTP requests succeeded. It does not deploy or stop the lab, and leaves baseline routes
enabled. Results are saved under `results/` (override with `RESULTS_DIR=/path`).

## Scenario format

    steps:
      - impair: {link: core, mtu: 1400}                       # set-mtu.sh
      - impair: {link: core, netem: {delay: 50ms, loss: "1%"}} # set-netem.sh
      - impair: clear                                         # clear-impairments.sh
      - job: {agent: host-a1, type: ping, repeat: 3, params: {target: "@host-b1", count: 10}}
      - sleep: 5

`@host-b1` is replaced by that agent's `lan` address from `agents.yml`, anywhere in a string.
Jobs run one at a time, in order. A job that ends `failed` or `timeout` does not stop the run
but makes `p4ctl` exit with status 1. Unless `--keep-impairments` is given, the lab is cleared
at the end of a run that applied impairments.
