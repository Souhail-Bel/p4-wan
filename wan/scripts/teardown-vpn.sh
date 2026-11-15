#!/usr/bin/env bash
# Tear down any active VPN tunnel (WireGuard, IPsec) or baseline routes,
# restoring pristine LAN-to-LAN isolation without destroying the lab topology.
#
# Usage: teardown-vpn.sh
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source-path=SCRIPTDIR source=lib.sh
. "$here/lib.sh"

require_running ce-a
require_running ce-b
require_running isp1
require_running isp2

echo "Tearing down VPN tunnels and restoring LAN isolation..."

# 1. Clean ce-a
dexec ce-a ip link del dev wg0 2>/dev/null || true
dexec ce-a ip link del dev ipsec0 2>/dev/null || true
dexec ce-a swanctl --terminate --ike net-net >/dev/null 2>&1 || true
dexec ce-a pkill charon >/dev/null 2>&1 || true
dexec ce-a ip xfrm state flush 2>/dev/null || true
dexec ce-a ip xfrm policy flush 2>/dev/null || true
dexec ce-a ip route del 10.2.0.0/24 2>/dev/null || true
dexec ce-a ip route del 10.99.1.0/30 2>/dev/null || true
dexec ce-a ip route del 10.99.2.0/30 2>/dev/null || true
dexec ce-a iptables -t mangle -F FORWARD 2>/dev/null || true
dexec ce-a ip route flush cache 2>/dev/null || true

# 2. Clean ce-b
dexec ce-b ip link del dev wg0 2>/dev/null || true
dexec ce-b ip link del dev ipsec0 2>/dev/null || true
dexec ce-b swanctl --terminate --ike net-net >/dev/null 2>&1 || true
dexec ce-b pkill charon >/dev/null 2>&1 || true
dexec ce-b ip xfrm state flush 2>/dev/null || true
dexec ce-b ip xfrm policy flush 2>/dev/null || true
dexec ce-b ip route del 10.1.0.0/24 2>/dev/null || true
dexec ce-b ip route del 10.99.1.0/30 2>/dev/null || true
dexec ce-b ip route del 10.99.2.0/30 2>/dev/null || true
dexec ce-b iptables -t mangle -F FORWARD 2>/dev/null || true
dexec ce-b ip route flush cache 2>/dev/null || true

# 3. Clean host caches
if [[ "$(docker inspect -f '{{.State.Running}}' "$(ctr host-a1)" 2>/dev/null)" == true ]]; then
  dexec host-a1 ip route flush cache 2>/dev/null || true
fi
if [[ "$(docker inspect -f '{{.State.Running}}' "$(ctr host-b1)" 2>/dev/null)" == true ]]; then
  dexec host-b1 ip route flush cache 2>/dev/null || true
fi

# 4. Turn off baseline routing on ISP
"$here/baseline.sh" off >/dev/null 2>&1 || true

# 5. Reset recorded state
state_file="$here/../.active_strategy"
rm -f "$state_file"
echo "none" > "$state_file"

echo "Teardown complete: LAN A (10.1.0.0/24) and LAN B (10.2.0.0/24) are isolated."
