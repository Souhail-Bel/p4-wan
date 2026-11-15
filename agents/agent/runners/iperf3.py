"""iperf3 job (client side). The server side is started by the agent itself (see server.py)."""
import json

from . import JobFailed, boolean, common, ipv4, num, run_cmd, timeout


def validate(params):
    p = common(params)
    ipv4(p, "target")
    if p.setdefault("protocol", "tcp") not in ("tcp", "udp"):
        raise ValueError("protocol must be 'tcp' or 'udp'")
    duration = num(p, "duration_s", 10, 1, 3600, integer=True)
    num(p, "parallel", 1, 1, 128, integer=True)
    boolean(p, "reverse", False)
    for key in ("bitrate_mbps", "mss"):          # null means "unset"
        if p.get(key) is None:
            p.pop(key, None)
    if p["protocol"] == "udp" and "mss" in p:
        raise ValueError("mss applies to TCP only")
    if p["protocol"] == "tcp" and "bitrate_mbps" in p:
        raise ValueError("bitrate_mbps applies to UDP only")
    if "mss" in p:
        num(p, "mss", None, 88, 9000, integer=True)
    if "bitrate_mbps" in p:
        num(p, "bitrate_mbps", None, 0.001)
    timeout(p, max(60, duration + 30))
    return p


def build_cmd(p):
    cmd = ["iperf3", "-c", p["target"], "-J", "-t", str(p["duration_s"]), "-P", str(p["parallel"])]
    if p["protocol"] == "udp":
        rate = f"{p['bitrate_mbps']}M" if "bitrate_mbps" in p else "0"   # 0 = unlimited
        cmd += ["-u", "-b", rate]
    if "mss" in p:
        cmd += ["-M", str(p["mss"])]
    if p["reverse"]:
        cmd.append("-R")
    return cmd


def parse(stdout, protocol):
    try:
        data = json.loads(stdout)
    except ValueError:
        raise JobFailed("iperf3 returned no JSON: " + stdout.strip()[:200])
    if data.get("error"):
        raise JobFailed(data["error"])
    try:
        end = data["end"]
        cpu = end.get("cpu_utilization_percent", {})
        result = {"goodput_mbps": None, "retransmits": None, "jitter_ms": None, "loss_pct": None,
                  "cpu_local_pct": _r(cpu.get("host_total")), "cpu_remote_pct": _r(cpu.get("remote_total"))}
        if protocol == "tcp":
            result["goodput_mbps"] = _r(end["sum_received"]["bits_per_second"] / 1e6)
            result["retransmits"] = end["sum_sent"].get("retransmits")
        else:
            s = end["sum"]
            lost = s.get("lost_percent") or 0.0
            if "sum_received" in end:
                bps = end["sum_received"]["bits_per_second"]
            else:                                  # older iperf3: "sum" is the sender's rate
                bps = s["bits_per_second"] * (1 - lost / 100)
            result["goodput_mbps"] = _r(bps / 1e6)
            result["jitter_ms"] = _r(s.get("jitter_ms"))
            result["loss_pct"] = _r(lost)
    except (KeyError, TypeError):
        raise JobFailed("unexpected iperf3 JSON structure")
    return result


def _r(v):
    return None if v is None else round(v, 2)


def run(p):
    proc = run_cmd(build_cmd(p), p["timeout_s"])
    return parse(proc.stdout, p["protocol"])
