#!/usr/bin/env bash
# Deploy and switch between network strategies on ce-a and ce-b:
#   baseline   - Unencrypted reference path via ISP static routing
#   ipsec      - IPsec/IKEv2 (StrongSwan ESP tunnel mode) with optional MSS clamping
#   wireguard  - WireGuard kernel-space site-to-site tunnel (wg0)
#
# Usage: deploy-strategy.sh <baseline|ipsec|wireguard> [--clamp-mss] [--mtu <bytes>]
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source-path=SCRIPTDIR source=lib.sh
. "$here/lib.sh"

usage() {
  echo "Usage: $0 <baseline|ipsec|wireguard> [--clamp-mss] [--mtu <bytes>]" >&2
  exit 2
}

[[ $# -ge 1 ]] || usage
strategy=$1
shift

clamp_mss=false
mtu=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --clamp-mss) clamp_mss=true; shift ;;
    --mtu) mtu=$2; shift 2 ;;
    *) usage ;;
  esac
done

require_running ce-a
require_running ce-b
require_running isp1
require_running isp2

# Always start from a clean state
"$here/teardown-vpn.sh" >/dev/null 2>&1 || true

state_file="$here/../.active_strategy"

case "$strategy" in
  baseline)
    echo "Deploying Strategy 1: Unencrypted Baseline..."
    "$here/baseline.sh" on >/dev/null
    echo "baseline" > "$state_file"
    echo "Baseline deployed: ISP routers forward LAN A <-> LAN B without encryption."
    ;;

  wireguard)
    wg_mtu=${mtu:-1420}
    echo "Deploying Strategy 3: WireGuard Site-to-Site VPN (MTU $wg_mtu, MSS clamp: $clamp_mss)..."

    # Generate key pairs on the routers
    key_a=$(dexec ce-a wg genkey)
    pub_a=$(echo "$key_a" | dexec ce-a wg pubkey)

    key_b=$(dexec ce-b wg genkey)
    pub_b=$(echo "$key_b" | dexec ce-b wg pubkey)

    # Configure ce-a
    dexec ce-a ip link add dev wg0 type wireguard
    dexec ce-a ip addr add 10.99.2.1/30 dev wg0
    dexec ce-a sh -c "printf '%s' '$key_a' > /tmp/wg_priv.key"
    dexec ce-a wg set wg0 \
      private-key /tmp/wg_priv.key \
      listen-port 51820 \
      peer "$pub_b" \
      endpoint 192.0.2.2:51820 \
      allowed-ips 10.99.2.2/32,10.2.0.0/24 \
      persistent-keepalive 25
    dexec ce-a ip link set mtu "$wg_mtu" dev wg0
    dexec ce-a ip link set wg0 up
    dexec ce-a ip route replace 10.2.0.0/24 dev wg0

    # Configure ce-b
    dexec ce-b ip link add dev wg0 type wireguard
    dexec ce-b ip addr add 10.99.2.2/30 dev wg0
    dexec ce-b sh -c "printf '%s' '$key_b' > /tmp/wg_priv.key"
    dexec ce-b wg set wg0 \
      private-key /tmp/wg_priv.key \
      listen-port 51820 \
      peer "$pub_a" \
      endpoint 203.0.113.2:51820 \
      allowed-ips 10.99.2.1/32,10.1.0.0/24 \
      persistent-keepalive 25
    dexec ce-b ip link set mtu "$wg_mtu" dev wg0
    dexec ce-b ip link set wg0 up
    dexec ce-b ip route replace 10.1.0.0/24 dev wg0

    # TCP MSS clamping if requested
    if [[ "$clamp_mss" == true ]]; then
      dexec ce-a iptables -t mangle -A FORWARD -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu
      dexec ce-b iptables -t mangle -A FORWARD -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu
    fi

    # Flush caches and initiate initial handshake
    dexec ce-a ip route flush cache 2>/dev/null || true
    dexec ce-b ip route flush cache 2>/dev/null || true
    dexec ce-a ping -c 1 -W 1 10.99.2.2 >/dev/null 2>&1 || true

    echo "wireguard" > "$state_file"
    echo "WireGuard deployed: wg0 (10.99.2.1 <-> 10.99.2.2) protecting LAN A <-> LAN B."
    ;;

  ipsec)
    ipsec_mtu=${mtu:-1500}
    echo "Deploying Strategy 2: IPsec/IKEv2 Site-to-Site VPN (MTU $ipsec_mtu, MSS clamp: $clamp_mss)..."

    psk="GL3-P4-StrongSwan-WireGuard-Secret2026!"

    # 1. ce-a configs (initiator)
    dexec ce-a sh -c "cat > /etc/ipsec.conf <<'EOF'
config setup
    charondebug=\"ike 1, knl 1, cfg 1\"

conn %default
    keyexchange=ikev2
    ike=aes128gcm16-prfsha256-curve25519,aes256gcm16-prfsha384-ecp384,aes128-sha256-modp2048!
    esp=aes128gcm16,aes256gcm16,aes128-sha256!
    authby=secret
    auto=add
    type=tunnel
    dpdaction=restart
    closeaction=restart

conn net-net
    left=203.0.113.2
    leftid=@ce-a.p4wan.local
    leftsubnet=10.1.0.0/24,10.99.1.1/32
    right=192.0.2.2
    rightid=@ce-b.p4wan.local
    rightsubnet=10.2.0.0/24,10.99.1.2/32
EOF"

    dexec ce-a sh -c "cat > /etc/ipsec.secrets <<'EOF'
@ce-a.p4wan.local @ce-b.p4wan.local : PSK \"$psk\"
EOF"
    dexec ce-a chmod 600 /etc/ipsec.secrets

    # 2. ce-b configs (responder; avoids duplicate simultaneous IKE/Child SAs)
    dexec ce-b sh -c "cat > /etc/ipsec.conf <<'EOF'
config setup
    charondebug=\"ike 1, knl 1, cfg 1\"

conn %default
    keyexchange=ikev2
    ike=aes128gcm16-prfsha256-curve25519,aes256gcm16-prfsha384-ecp384,aes128-sha256-modp2048!
    esp=aes128gcm16,aes256gcm16,aes128-sha256!
    authby=secret
    auto=add
    type=tunnel
    dpdaction=clear
    closeaction=none

conn net-net
    left=192.0.2.2
    leftid=@ce-b.p4wan.local
    leftsubnet=10.2.0.0/24,10.99.1.2/32
    right=203.0.113.2
    rightid=@ce-a.p4wan.local
    rightsubnet=10.1.0.0/24,10.99.1.1/32
EOF"

    dexec ce-b sh -c "cat > /etc/ipsec.secrets <<'EOF'
@ce-b.p4wan.local @ce-a.p4wan.local : PSK \"$psk\"
EOF"
    dexec ce-b chmod 600 /etc/ipsec.secrets

    # Assign overlay addresses to loopbacks and source-hinted routes so 10.99.1.1 <-> 10.99.1.2
    # always select the overlay IP as source when pinging across the tunnel.
    dexec ce-a ip addr replace 10.99.1.1/32 dev lo
    dexec ce-b ip addr replace 10.99.1.2/32 dev lo
    dexec ce-a ip route replace 10.99.1.2/32 via 203.0.113.1 dev eth2 src 10.99.1.1
    dexec ce-b ip route replace 10.99.1.1/32 via 192.0.2.1 dev eth2 src 10.99.1.2

    # Start StrongSwan (responder first, then initiator) and wait for charon before bringing SA up
    if ! dexec ce-b ipsec start >/dev/null 2>&1; then
      dexec ce-b /usr/libexec/ipsec/charon >/dev/null 2>&1 &
    fi
    if ! dexec ce-a ipsec start >/dev/null 2>&1; then
      dexec ce-a /usr/libexec/ipsec/charon >/dev/null 2>&1 &
    fi

    for _ in $(seq 1 20); do
      if dexec ce-a ipsec status >/dev/null 2>&1 && dexec ce-b ipsec status >/dev/null 2>&1; then
        break
      fi
      sleep 0.5
    done
    dexec ce-a ipsec up net-net >/dev/null 2>&1 || true

    # TCP MSS clamping or custom MTU clamp if requested (account for ~60B ESP overhead)
    if [[ "$clamp_mss" == true ]]; then
      dexec ce-a iptables -t mangle -A FORWARD -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu
      dexec ce-b iptables -t mangle -A FORWARD -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu
    elif [[ -n "$mtu" && "$mtu" -lt 1500 ]]; then
      mss_val=$((mtu - 100))
      ((mss_val < 536)) && mss_val=536
      dexec ce-a iptables -t mangle -A FORWARD -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --set-mss "$mss_val"
      dexec ce-b iptables -t mangle -A FORWARD -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --set-mss "$mss_val"
    fi

    # Flush caches and verify/warm SA traffic
    dexec ce-a ip route flush cache 2>/dev/null || true
    dexec ce-b ip route flush cache 2>/dev/null || true
    dexec ce-a ping -I 10.99.1.1 -c 1 -W 2 10.99.1.2 >/dev/null 2>&1 || true

    echo "ipsec" > "$state_file"
    echo "IPsec deployed: IKEv2 ESP tunnel mode protecting LAN A <-> LAN B."
    ;;

  *)
    usage
    ;;
esac
