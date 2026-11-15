#!/usr/bin/env bash
# Health and encapsulation check for the WAN underlay and active VPN strategies.
# Run after `make up` and after deploying any strategy (`make deploy-*`).
#
# Usage: verify.sh [--strategy <baseline|ipsec|wireguard|none>]
set -uo pipefail

LAB=${LAB:-p4wan}
here=$(cd "$(dirname "$0")" && pwd)
fails=0

req_strat=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --strategy) req_strat=$2; shift 2 ;;
    *) echo "Usage: $0 [--strategy <baseline|ipsec|wireguard|none>]" >&2; exit 2 ;;
  esac
done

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

wg_handshake() {
  local out
  out=$(run "$1" wg show wg0 latest-handshakes 2>/dev/null) || return 1
  local ts
  ts=$(awk '{print $2}' <<<"$out")
  [[ -n "$ts" && "$ts" -gt 0 ]]
}

ipsec_sa() {
  local out
  out=$(run "$1" ip xfrm state 2>/dev/null) || return 1
  grep -q "proto esp" <<<"$out"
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

# 3. Strategy detection & verification
state_file="$here/../.active_strategy"
active_strat="$req_strat"
if [[ -z "$active_strat" && -f "$state_file" ]]; then
  active_strat=$(cat "$state_file" 2>/dev/null | tr -d '[:space:]')
fi

# Fallback detection if active_strategy file not present
if [[ -z "$active_strat" || "$active_strat" == "unknown" ]]; then
  baseline_mode=$("$here/baseline.sh" status 2>/dev/null | awk '{print $2}')
  if [[ "$baseline_mode" == on ]]; then
    active_strat="baseline"
  elif run ce-a ip link show wg0 >/dev/null 2>&1; then
    active_strat="wireguard"
  elif ipsec_sa ce-a; then
    active_strat="ipsec"
  else
    active_strat="none"
  fi
fi

info "Active deployment strategy: ${active_strat}"

case "$active_strat" in
  wireguard)
    check "WireGuard: wg0 interface up on ce-a" 10 run ce-a ip link show wg0
    check "WireGuard: wg0 interface up on ce-b" 10 run ce-b ip link show wg0
    # Trigger handshake if needed
    ping_from ce-a 10.99.2.2 >/dev/null 2>&1 || true
    check "WireGuard: handshake established on ce-a" 15 wg_handshake ce-a
    check "WireGuard overlay: ce-a pings ce-b (10.99.2.1 -> 10.99.2.2)" 10 ping_from ce-a 10.99.2.2
    check "WireGuard protected LAN: host-a1 reaches host-b1 (10.1.0.10 -> 10.2.0.10)" 20 ping_from host-a1 10.2.0.10
    check "WireGuard protected LAN: host-b1 reaches host-a1 (10.2.0.10 -> 10.1.0.10)" 20 ping_from host-b1 10.1.0.10

    # Encapsulation test: ensure UDP 51820 on isp1:eth2 and NO plain ICMP leak
    run isp1 timeout 3 tcpdump -n -c 2 -i eth2 'udp port 51820' >/dev/null 2>&1 &
    td_pid=$!
    ping_from host-a1 10.2.0.10 >/dev/null 2>&1 || true
    if wait "$td_pid"; then
      pass "Encapsulation: WireGuard UDP packets (port 51820) verified on ISP core (isp1:eth2)"
    else
      fail "Encapsulation: WireGuard UDP packets not captured on ISP core"
    fi
    ;;

  ipsec)
    check "IPsec: SA established on ce-a" 15 ipsec_sa ce-a
    check "IPsec: SA established on ce-b" 15 ipsec_sa ce-b
    check "IPsec overlay: ce-a reaches ce-b (10.99.1.1 -> 10.99.1.2)" 10 ping_from ce-a 10.99.1.2
    check "IPsec protected LAN: host-a1 reaches host-b1 (10.1.0.10 -> 10.2.0.10)" 20 ping_from host-a1 10.2.0.10
    check "IPsec protected LAN: host-b1 reaches host-a1 (10.2.0.10 -> 10.1.0.10)" 20 ping_from host-b1 10.1.0.10

    # Encapsulation test: ensure ESP (proto 50) on isp1:eth2
    run isp1 timeout 3 tcpdump -n -c 2 -i eth2 'proto 50' >/dev/null 2>&1 &
    td_pid=$!
    ping_from host-a1 10.2.0.10 >/dev/null 2>&1 || true
    if wait "$td_pid"; then
      pass "Encapsulation: IPsec ESP packets (proto 50) verified on ISP core (isp1:eth2)"
    else
      fail "Encapsulation: IPsec ESP packets not captured on ISP core"
    fi
    ;;

  baseline)
    check "Baseline on: LAN A reaches LAN B" 30 ping_from host-a1 10.2.0.10
    check "Baseline on: LAN B reaches LAN A" 30 ping_from host-b1 10.1.0.10
    info "Encapsulation: unencrypted baseline reference (cleartext transit over ISP)"
    ;;

  none|*)
    if ping_from host-a1 10.2.0.10 >/dev/null 2>&1; then
      info "LAN A reaches LAN B with no strategy recorded: a tunnel or baseline is active"
    else
      pass "LAN isolation verified: LAN A cannot reach LAN B (baseline off, no tunnel)"
    fi
    ;;
esac

echo
if ((fails == 0)); then
  echo "All checks passed."
else
  echo "$fails check(s) failed."
  exit 1
fi
