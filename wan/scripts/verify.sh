#!/usr/bin/env bash
# Health check for the WAN underlay. Run after `make up`.
# Routing needs up to a minute to converge, so slow checks retry.
#
# Usage: verify.sh
set -uo pipefail

LAB=${LAB:-p4wan}
here=$(cd "$(dirname "$0")" && pwd)
fails=0

ctr() { echo "clab-${LAB}-$1"; }
run() { docker exec "$(ctr "$1")" "${@:2}"; }

pass() { printf 'PASS  %s\n' "$1"; }
fail() { printf 'FAIL  %s\n' "$1"; fails=$((fails + 1)); }
info() { printf 'INFO  %s\n' "$1"; }

# check <description> <timeout_s> <command...>: retry every 2 s until it succeeds
check() {
  local desc=$1 timeout=$2 end
  shift 2
  end=$((SECONDS + timeout))
  until "$@" >/dev/null 2>&1; do
    if ((SECONDS >= end)); then fail "$desc"; return; fi
    sleep 2
  done
  pass "$desc"
}

ping_from() { run "$1" ping -c 2 -W 2 "${@:2}"; }

ospf_full() {
  local out
  out=$(run "$1" vtysh -c "show ip ospf neighbor") || return 1
  grep -q Full <<<"$out"
}

# 1. Every node is running
down=0
for n in host-a1 ce-a isp1 isp2 ce-b host-b1; do
  if [[ "$(docker inspect -f '{{.State.Running}}' "$(ctr "$n")" 2>/dev/null)" != true ]]; then
    fail "$n is not running"
    down=1
  fi
done
if ((down)); then
  echo "Start the lab first: make up" >&2
  exit 1
fi
pass "all six nodes are running"

# 2. Core routing and WAN reachability
check "OSPF: isp1 sees isp2 as Full" 60 ospf_full isp1
check "OSPF: isp2 sees isp1 as Full" 60 ospf_full isp2
check "host-a1 reaches its edge router (10.1.0.1)" 10 ping_from host-a1 10.1.0.1
check "host-b1 reaches its edge router (10.2.0.1)" 10 ping_from host-b1 10.2.0.1
check "ce-a WAN reaches ce-b WAN (203.0.113.2 -> 192.0.2.2)" 30 ping_from ce-a -I 203.0.113.2 192.0.2.2
check "ce-b WAN reaches ce-a WAN (192.0.2.2 -> 203.0.113.2)" 30 ping_from ce-b -I 192.0.2.2 203.0.113.2

# 3. LAN to LAN: isolated without a tunnel, reachable in baseline mode
mode=$("$here/baseline.sh" status 2>/dev/null | awk '{print $2}')
if [[ "$mode" == on ]]; then
  check "baseline on: LAN A reaches LAN B" 30 ping_from host-a1 10.2.0.10
  check "baseline on: LAN B reaches LAN A" 30 ping_from host-b1 10.1.0.10
elif ping_from host-a1 10.2.0.10 >/dev/null 2>&1; then
  info "LAN A reaches LAN B with baseline off: a tunnel is probably up"
else
  pass "baseline off: LANs are isolated until a tunnel is up (expected)"
fi

echo
if ((fails == 0)); then
  echo "All checks passed."
else
  echo "$fails check(s) failed."
  exit 1
fi
