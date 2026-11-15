"""Shared helpers for the job runners.

A runner module exposes:
  validate(params) -> params   normalised params with defaults; raises ValueError (HTTP 400)
  run(params)      -> dict     the "result" object of the contract; raises JobFailed / JobTimeout
"""
import ipaddress
import subprocess


class JobFailed(Exception):
    """The agent could not run the test (missing tool, invalid target, ...)."""


class JobTimeout(Exception):
    """The test did not finish within timeout_s."""


def common(params):
    if not isinstance(params, dict):
        raise ValueError("params must be an object")
    return dict(params)


def num(p, key, default, lo, hi=None, integer=False):
    """Validate p[key] (setting the default if absent) as a number in [lo, hi]."""
    v = p.setdefault(key, default)
    kind = int if integer else (int, float)
    if isinstance(v, bool) or not isinstance(v, kind) or v < lo or (hi is not None and v > hi):
        what = "an integer" if integer else "a number"
        rng = f">= {lo}" + (f" and <= {hi}" if hi is not None else "")
        raise ValueError(f"{key} must be {what} {rng}")
    return v


def ipv4(p, key):
    try:
        ipaddress.IPv4Address(str(p.get(key)))
    except ValueError:
        raise ValueError(f"{key} is required and must be an IPv4 address")


def boolean(p, key, default):
    v = p.setdefault(key, default)
    if not isinstance(v, bool):
        raise ValueError(f"{key} must be true or false")
    return v


def timeout(p, default):
    return num(p, "timeout_s", default, 1, 3600)


def run_cmd(cmd, timeout_s):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout_s)
    except FileNotFoundError:
        raise JobFailed(f"{cmd[0]} is not installed on this host")
    except subprocess.TimeoutExpired:
        raise JobTimeout(f"{cmd[0]} did not finish within {timeout_s}s")
