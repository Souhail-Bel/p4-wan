"""ping job (iputils-ping). Used for latency, loss and PMTUD tests (df + size)."""
import re

from . import JobFailed, boolean, common, ipv4, num, run_cmd, timeout

_SUMMARY = re.compile(r"(\d+) packets transmitted, (\d+) (?:packets )?received.*?([\d.]+)% packet loss")
_RTT = re.compile(r"=\s*([\d.]+)/([\d.]+)/([\d.]+)/([\d.]+)\s*ms")
_ICMP_ERROR = re.compile(r"message too long|frag(?:mentation)? needed|unreachable|time to live exceeded", re.I)


def validate(params):
    p = common(params)
    ipv4(p, "target")
    num(p, "count", 10, 1, 1000, integer=True)
    num(p, "interval_s", 0.2, 0.01, 10)
    num(p, "size", 56, 0, 65507, integer=True)
    boolean(p, "df", False)
    timeout(p, 60)
    return p


def parse(output):
    """Turn ping output into the contract's result object, or None if there is no summary line."""
    m = _SUMMARY.search(output)
    if not m:
        return None
    r = _RTT.search(output)
    rtt = dict(zip(("min", "avg", "max", "mdev"), map(float, r.groups()))) if r else dict.fromkeys(("min", "avg", "max", "mdev"))
    errors = []
    for line in output.splitlines():
        if _ICMP_ERROR.search(line):
            line = re.sub(r"\s*icmp_seq=\d+", "", line).strip()
            if line not in errors:
                errors.append(line)
    return {"sent": int(m[1]), "received": int(m[2]), "loss_pct": float(m[3]),
            "rtt_ms": rtt, "icmp_errors": errors[:10]}


def run(p):
    cmd = ["ping", "-n", "-c", str(p["count"]), "-i", str(p["interval_s"]),
           "-s", str(p["size"]), "-W", "2"]
    if p["df"]:
        cmd += ["-M", "do"]
    cmd.append(p["target"])
    proc = run_cmd(cmd, p["timeout_s"])
    result = parse(proc.stdout + "\n" + proc.stderr)
    if result is None:
        raise JobFailed((proc.stderr or proc.stdout).strip() or "ping produced no summary")
    return result
