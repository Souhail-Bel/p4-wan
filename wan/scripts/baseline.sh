#!/usr/bin/env bash
# Baseline mode: the ISP routers carry both site LANs, giving an unencrypted
# reference path between host-a1 and host-b1 for comparisons with the VPNs.
# Routes live in the running config only, so a redeploy starts with baseline off.
#
# Usage: baseline.sh on|off|status
set -euo pipefail

LAB=${LAB:-p4wan}
ctr() { echo "clab-${LAB}-$1"; }

# routes <"ip route"|"no ip route">: each ISP router learns both LANs
routes() {
  docker exec "$(ctr isp1)" vtysh -c "configure terminal" \
    -c "$1 10.1.0.0/24 203.0.113.2" -c "$1 10.2.0.0/24 198.51.100.2"
  docker exec "$(ctr isp2)" vtysh -c "configure terminal" \
    -c "$1 10.2.0.0/24 192.0.2.2" -c "$1 10.1.0.0/24 198.51.100.1"
}

# has <node> <prefix>: is the static route present in the running config?
has() {
  local cfg
  cfg=$(docker exec "$(ctr "$1")" vtysh -c "show running-config")
  grep -q "^ip route $2" <<<"$cfg"
}

state() {
  if has isp1 10.1.0.0/24 && has isp2 10.2.0.0/24; then echo on; else echo off; fi
}

case "${1:-}" in
  on)
    routes "ip route" >/dev/null
    ;;
  off)
    # "no ip route" warns when a route is already gone; the final state check decides.
    routes "no ip route" >/dev/null 2>&1 || true
    ;;
  status) ;;
  *)
    echo "Usage: $0 on|off|status" >&2
    exit 2
    ;;
esac

now=$(state)
echo "baseline: $now"
if [[ "${1}" != status && "$now" != "$1" ]]; then
  echo "baseline.sh: could not switch baseline $1" >&2
  exit 1
fi
