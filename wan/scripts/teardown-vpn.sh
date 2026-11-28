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

clean_ce() {
  local node=$1 remote_lan=$2 local_ov=$3 remote_ov=$4
  dexec "$node" ip link del dev wg0 2>/dev/null || true
  dexec "$node" ip link del dev ipsec0 2>/dev/null || true
  dexec "$node" ipsec down net-net >/dev/null 2>&1 || true
  dexec "$node" ipsec stop >/dev/null 2>&1 || true
  dexec "$node" swanctl --terminate --ike net-net >/dev/null 2>&1 || true
  dexec "$node" pkill -x starter >/dev/null 2>&1 || true
  dexec "$node" pkill -x charon >/dev/null 2>&1 || true
  dexec "$node" rm -f /etc/ipsec.conf /etc/ipsec.secrets /tmp/wg_priv.key 2>/dev/null || true
  dexec "$node" ip xfrm state flush 2>/dev/null || true
  dexec "$node" ip xfrm policy flush 2>/dev/null || true
  dexec "$node" ip addr del "$local_ov" dev lo 2>/dev/null || true
  dexec "$node" ip route del "${remote_ov%/*}/32" 2>/dev/null || true
  dexec "$node" ip route del "$remote_lan" 2>/dev/null || true
  dexec "$node" ip route del 10.99.1.0/30 2>/dev/null || true
  dexec "$node" ip route del 10.99.2.0/30 2>/dev/null || true
  dexec "$node" iptables -t mangle -F FORWARD 2>/dev/null || true
  dexec "$node" ip route flush cache 2>/dev/null || true
}

# 1. Clean ce-a and ce-b
clean_ce ce-a 10.2.0.0/24 10.99.1.1/32 10.99.1.2/32
clean_ce ce-b 10.1.0.0/24 10.99.1.2/32 10.99.1.1/32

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
