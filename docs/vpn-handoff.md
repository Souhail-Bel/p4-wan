# VPN hand-off

For the IPsec (strongSwan) and WireGuard teams. The underlay is built and checked by `make verify`; nothing in `wan/` sets up a tunnel. This page lists what you can rely on, and what to agree on before editing shared files.

## What you start from

| | |
|---|---|
| Tunnel endpoints | `ce-a` WAN `203.0.113.2`, `ce-b` WAN `192.0.2.2` |
| Networks to protect | LAN A `10.1.0.0/24` (`host-a1` is `10.1.0.10`), LAN B `10.2.0.0/24` (`host-b1` is `10.2.0.10`) |
| Overlay subnets | IPsec `10.99.1.0/30`, WireGuard `10.99.2.0/30` (`ce-a` is `.1`, `ce-b` is `.2`) |
| Underlay | `isp1` and `isp2` route only the WAN addresses. They do not know the LANs, so the LANs cannot reach each other without a tunnel |

All addresses are in [addressing.md](addressing.md).

Keep baseline mode off (`make baseline-off`) while you test a tunnel. With it on, the ISP carries the LANs itself, and a working ping proves nothing about your tunnel. Take the unencrypted reference measurements with all tunnels down.

## Adding the VPN software

The router image has FRR, iproute2, tc and tcpdump. Add the VPN tools in a layer of your own, so the foundation image stays untouched:

```dockerfile
# wan/images/router-vpn/Dockerfile
FROM p4-router:latest
RUN apk add --no-cache strongswan wireguard-tools
```

Alpine's `strongswan` package ships `charon` and the `swanctl` and `ipsec` commands. `wireguard-tools` ships `wg` and `wg-quick`. Then:

1. Build the image (`docker build -t p4-router-vpn wan/images/router-vpn`) and add a Make target next to `build`.
2. Point `ce-a` and `ce-b` in `wan/topology.clab.yml` at `p4-router-vpn:latest`.
3. Put per-node config next to the FRR config (for example `wan/configs/ce-a/swanctl.conf` and `wan/configs/ce-a/wg0.conf`) and mount it with `binds`, as `frr.conf` is.
4. Start the daemons from the node's `exec:` list. The image's entrypoint only starts FRR.

Both teams edit `ce-a` and `ce-b` in the same topology file. Agree on one shared image with both tool sets, so the two tunnels can run side by side, and let one person land that change first. After that, each team only adds its own files.

## Kernel prerequisites

Containers use the host's kernel, so the modules must exist on the host: `esp4` and `xfrm_user` for IPsec, `wireguard` for WireGuard. `make check-host` reports any that are missing.

## Routing

The CE routers send everything unknown to the ISP. A policy-based IPsec tunnel needs no extra route: traffic that matches the policy is encrypted after the routing decision. A route-based tunnel (WireGuard, or IPsec with a tunnel interface) needs a route for the remote LAN through the tunnel interface, for example `ip route add 10.2.0.0/24 dev wg0` on `ce-a`. That route is more specific than the default one, so it wins.

## Checking your work

- **Is it encrypted?** Capture on the ISP core link while a ping runs across: `wan/scripts/capture.sh isp1 eth2 10`. You should see ESP packets (IPsec) or UDP packets (WireGuard, default port 51820), never ICMP between `10.1.0.10` and `10.2.0.10`.
- **MTU:** a tunnel adds overhead, so the largest packet that fits without fragmentation shrinks. Lower the core MTU with `wan/scripts/set-mtu.sh core 1400`, then send packets with the DF bit set from `host-a1`: `docker exec clab-p4wan-host-a1 ping -M do -c3 -s 1372 10.2.0.10` (the payload is the packet size minus 28).
- **Bad links:** `wan/scripts/set-netem.sh core delay=50ms loss=1%` adds latency and loss for both tunnels alike. `make reset-links` removes it.
- **Automated runs:** the test agents in `agents/` run ping, iperf3 and HTTP tests across the WAN and write JSON results. See [agent-contract.md](agent-contract.md).

## Keys

Use throwaway lab keys. Do not commit real credentials, and keep generated keys out of git (add them to `.gitignore`).
