#!/usr/bin/env python3
"""p4ctl: run scenarios against the agents and store the results (docs/agent-contract.md).

  python3 agents/controller/p4ctl.py health
  python3 agents/controller/p4ctl.py run agents/scenarios/baseline.yml

Each job record is written, one per line, to results/<run_id>/<scenario>.jsonl with the extra
fields run_id, scenario and impairment. Jobs run one at a time, in order.
"""
import argparse
import copy
import datetime
import json
import re
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

try:
    import yaml
except ImportError:
    try:
        from . import _yaml as yaml
    except ImportError:
        import _yaml as yaml

REPO = Path(__file__).resolve().parents[2]
DEFAULT_AGENTS = Path(__file__).with_name("agents.yml")
FINAL = {"done", "failed", "timeout"}
NETEM_KEYS = ("delay", "jitter", "loss", "rate")
POLL_S = 0.5


class P4Error(Exception):
    pass


# ---------------------------------------------------------------- files and agents

def load_yaml(path):
    try:
        with open(path) as f:
            return yaml.safe_load(f) or {}
    except (OSError, yaml.YAMLError) as e:
        raise P4Error(f"cannot read {path}: {e}")


def load_agents(path):
    agents = load_yaml(path).get("agents")
    if not agents:
        raise P4Error(f"no 'agents' section in {path}")
    return agents


def resolve(value, agents):
    """Replace @agent-name by that agent's LAN address in every string (recursively)."""
    if isinstance(value, str):
        def lan(m):
            if m[1] not in agents:
                raise P4Error(f"unknown agent '@{m[1]}' (known: {', '.join(agents)})")
            return str(agents[m[1]]["lan"])
        return re.sub(r"@([A-Za-z0-9_-]+)", lan, value)
    if isinstance(value, dict):
        return {k: resolve(v, agents) for k, v in value.items()}
    if isinstance(value, list):
        return [resolve(v, agents) for v in value]
    return value


def api(base, method, path, body=None, timeout=10):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(base + path, data=data, method=method,
                                 headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return resp.status, json.load(resp)
    except urllib.error.HTTPError as e:
        try:
            return e.code, json.load(e)
        except ValueError:
            return e.code, {"error": str(e.reason)}
    except (urllib.error.URLError, OSError) as e:
        raise P4Error(f"cannot reach agent at {base}: {e}")


# ---------------------------------------------------------------- lab impairments

def lab(cmd, skip):
    """Run one of the wan/scripts/*.sh helpers from the repository root."""
    if skip:
        print("    (skipped) " + " ".join(cmd))
        return ""
    proc = subprocess.run(cmd, cwd=REPO, capture_output=True, text=True)
    if proc.returncode != 0:
        raise P4Error(f"{' '.join(cmd)} failed: {proc.stderr.strip() or proc.stdout.strip()}")
    return proc.stdout


def apply_impair(spec, state, skip=False):
    """Apply an impair step and update `state`, the lab state recorded with each job.

    State keys: "<link>_mtu" and "<link>_netem". A missing key means MTU 1500 / no Netem.
    """
    if spec == "clear":
        spec = {"clear": True}
    if not isinstance(spec, dict):
        raise P4Error("impair must be 'clear' or a mapping with link, mtu and/or netem")
    link = spec.get("link")
    if spec.get("clear"):
        lab(["wan/scripts/clear-impairments.sh"] + ([link] if link else []), skip)
        for key in [k for k in state if link is None or k.startswith(link + "_")]:
            del state[key]
        return
    if not link:
        raise P4Error("impair step needs a 'link' (access-a, core or access-b)")
    if "mtu" not in spec and "netem" not in spec:
        raise P4Error(f"impair on {link} needs 'mtu' and/or 'netem'")
    if "mtu" in spec:
        lab(["wan/scripts/set-mtu.sh", link, str(spec["mtu"])], skip)
        state[f"{link}_mtu"] = spec["mtu"]
    if "netem" in spec:
        netem = spec["netem"] or {}
        unknown = set(netem) - set(NETEM_KEYS)
        if not netem or unknown:
            raise P4Error(f"netem takes {', '.join(NETEM_KEYS)} (got {sorted(unknown) or 'nothing'})")
        lab(["wan/scripts/set-netem.sh", link] + [f"{k}={v}" for k, v in netem.items()], skip)
        state[f"{link}_netem"] = " ".join(f"{k} {v}" for k, v in netem.items())


def log_lab(path, title, skip):
    """Append `show-impairments.sh` output to the lab log (never fatal)."""
    try:
        text = lab(["wan/scripts/show-impairments.sh"], skip)
    except P4Error as e:
        text = f"(show-impairments failed: {e})\n"
    with open(path, "a") as f:
        f.write(f"## {title}\n{text}\n")


# ---------------------------------------------------------------- jobs

def run_job(agents, spec):
    """Submit one job to an agent and poll until it reaches a final state."""
    name = spec["agent"]
    base = agents[name]["api"]
    body = {"type": spec["type"], "params": resolve(spec.get("params", {}), agents)}
    for _ in range(120):                             # 429 = queue full: wait and retry
        status, resp = api(base, "POST", "/jobs", body)
        if status != 429:
            break
        time.sleep(1)
    if status != 202:
        raise P4Error(f"{name}: job rejected ({status}): {resp.get('error')}")
    wait_s = spec.get("wait_s", 300)
    end = time.monotonic() + wait_s
    while time.monotonic() < end:
        status, rec = api(base, "GET", f"/jobs/{resp['job_id']}")
        if status != 200:
            raise P4Error(f"{name}: job {resp['job_id']}: {rec.get('error')}")
        if rec["status"] in FINAL:
            return rec
        time.sleep(POLL_S)
    raise P4Error(f"{name}: job {resp['job_id']} not finished after {wait_s}s")


def summarize(rec):
    """One-line summary for the console; falls back to raw JSON so printing can never abort a run."""
    if rec["status"] != "done":
        return f"{rec['status']}: {rec['error']}"
    try:
        return _summarize(rec)
    except (KeyError, TypeError):
        return json.dumps(rec["result"])


def _summarize(rec):
    r = rec["result"]
    if rec["type"] == "ping":
        text = f"loss {r['loss_pct']}%, rtt avg {r['rtt_ms']['avg']} ms"
        return text + (f" | {r['icmp_errors'][0]}" if r["icmp_errors"] else "")
    if rec["type"] == "iperf3":
        text = f"goodput {r['goodput_mbps']} Mbit/s"
        for key, label in (("retransmits", "retransmits"), ("loss_pct", "loss %"), ("jitter_ms", "jitter ms")):
            if r.get(key) is not None:
                text += f", {label} {r[key]}"
        return text
    if rec["type"] == "http":
        return f"{r['ok']}/{r['requests']} ok, {r['throughput_mbps']} Mbit/s, p50 {r['latency_ms']['p50']} ms"
    return json.dumps(r)


def check(scenario, agents):
    """Fail early, before touching the lab, on a malformed scenario."""
    steps = scenario.get("steps")
    if not isinstance(steps, list) or not steps:
        raise P4Error("scenario needs a non-empty 'steps' list")
    for i, step in enumerate(steps, 1):
        kinds = [k for k in ("impair", "job", "sleep") if isinstance(step, dict) and k in step]
        if len(kinds) != 1:
            raise P4Error(f"step {i}: use exactly one of impair, job, sleep")
        if "job" in step:
            spec = step["job"]
            if not isinstance(spec, dict) or spec.get("agent") not in agents or "type" not in spec:
                raise P4Error(f"step {i}: job needs a known 'agent' ({', '.join(agents)}) and a 'type'")
            resolve(spec.get("params", {}), agents)


# ---------------------------------------------------------------- commands

def cmd_health(args):
    agents = load_agents(args.agents)
    bad = 0
    for name, agent in agents.items():
        try:
            status, body = api(agent["api"], "GET", "/health")
            print(f"{name}: {body.get('status')}  tools={body.get('tools')}  api_version={body.get('api_version')}")
            bad += status != 200
        except P4Error as e:
            print(f"{name}: {e}")
            bad += 1
    return 1 if bad else 0


def cmd_run(args):
    agents = load_agents(args.agents)
    scen_path = Path(args.scenario)
    scenario = load_yaml(scen_path)
    check(scenario, agents)
    name = scen_path.stem
    run_id = args.run_id or datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    out_dir = Path(args.results) / run_id
    out_dir.mkdir(parents=True, exist_ok=True)
    out_file, lab_log = out_dir / f"{name}.jsonl", out_dir / f"{name}.lab.log"
    print(f"run {run_id}, scenario {name} -> {out_file}")

    state, impaired, total, bad = {}, False, 0, 0
    try:
        log_lab(lab_log, "start", args.skip_impair)
        with open(out_file, "a") as out:
            for step in scenario["steps"]:
                if "impair" in step:
                    print(f"  impair: {step['impair']}")
                    apply_impair(step["impair"], state, args.skip_impair)
                    impaired = True
                    log_lab(lab_log, f"after impair {step['impair']}", args.skip_impair)
                elif "sleep" in step:
                    time.sleep(step["sleep"])
                else:
                    spec = step["job"]
                    for _ in range(spec.get("repeat", 1)):
                        rec = run_job(agents, spec)
                        rec.update(run_id=run_id, scenario=name, impairment=copy.deepcopy(state))
                        out.write(json.dumps(rec) + "\n")
                        out.flush()
                        total += 1
                        bad += rec["status"] != "done"
                        print(f"  {rec['agent']} {rec['type']:6} {summarize(rec)}")
    finally:
        if impaired and not args.keep_impairments:
            try:
                lab(["wan/scripts/clear-impairments.sh"], args.skip_impair)
            except P4Error as e:
                print(f"warning: could not clear impairments: {e}", file=sys.stderr)
    print(f"{total} jobs, {bad} not done")
    return 1 if bad else 0


def cmd_campaign(args):
    try:
        from . import campaign
    except ImportError:
        import campaign
    strats = [s.strip() for s in args.strategies.split(",") if s.strip()]
    profs = [p.strip() for p in args.profiles.split(",") if p.strip()]
    return campaign.run_campaign(
        strategies=strats,
        profiles=profs,
        results_dir=args.results,
        run_id=args.run_id,
        duration_s=args.duration,
        smoke=args.smoke,
    )


def main(argv=None):
    ap = argparse.ArgumentParser(prog="p4ctl", description=__doc__.split("\n")[0])
    ap.add_argument("--agents", default=str(DEFAULT_AGENTS), help="agents file (default: next to p4ctl.py)")
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("health", help="query /health on every agent")
    run = sub.add_parser("run", help="run a scenario file")
    run.add_argument("scenario")
    run.add_argument("--results", default=str(REPO / "results"), help="output directory (default: results/)")
    run.add_argument("--run-id", help="override the timestamp used as run_id")
    run.add_argument("--skip-impair", action="store_true",
                     help="do not call wan/scripts/*.sh (agent-only testing); impairments are still recorded")
    run.add_argument("--keep-impairments", action="store_true",
                     help="leave the lab impaired at the end (default: clear-impairments.sh)")

    camp = sub.add_parser("campaign", help="run multi-strategy x impairment profile campaign matrix")
    camp.add_argument("--strategies", default="baseline,ipsec,wireguard",
                      help="comma-separated strategies (default: baseline,ipsec,wireguard)")
    camp.add_argument("--profiles", default="nominal,high-latency,packet-loss,constrained-mtu-1400,constrained-mtu-1280",
                      help="comma-separated impairment profiles")
    camp.add_argument("--results", default=str(REPO / "results"), help="output directory (default: results/)")
    camp.add_argument("--run-id", help="override run_id")
    camp.add_argument("--duration", type=int, default=5, help="iperf3 duration in seconds (default: 5)")
    camp.add_argument("--smoke", action="store_true", help="fast smoke test mode")

    args = ap.parse_args(argv)
    try:
        return {"health": cmd_health, "run": cmd_run, "campaign": cmd_campaign}[args.cmd](args)
    except P4Error as e:
        print(f"error: {e}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
