# Addressing plan

Lab name: `p4wan`. Containerlab names containers `clab-p4wan-<node>`.

All WAN-side ranges come from documentation and benchmarking blocks (RFC 5737, RFC 2544), so they cannot clash with a real network.

## Topology

```
host-a1 ── ce-a ── isp1 ── isp2 ── ce-b ── host-b1
```

## Nodes and interfaces

| Node | Role | Image | eth1 | eth2 | Loopback | Mgmt |
|---|---|---|---|---|---|---|
| host-a1 | Site A host | `p4-host` | 10.1.0.10/24 | none | none | 172.20.20.11 |
| ce-a | Site A edge | `p4-router` | 10.1.0.1/24 (LAN) | 203.0.113.2/30 (WAN) | 198.18.0.11/32 | 172.20.20.21 |
| isp1 | ISP core | `p4-router` | 203.0.113.1/30 (to ce-a) | 198.51.100.1/30 (core) | 198.18.0.1/32 | 172.20.20.31 |
| isp2 | ISP core | `p4-router` | 198.51.100.2/30 (core) | 192.0.2.1/30 (to ce-b) | 198.18.0.2/32 | 172.20.20.32 |
| ce-b | Site B edge | `p4-router` | 10.2.0.1/24 (LAN) | 192.0.2.2/30 (WAN) | 198.18.0.12/32 | 172.20.20.22 |
| host-b1 | Site B host | `p4-host` | 10.2.0.10/24 | none | none | 172.20.20.12 |

## Links

| Link | Subnet | Ends |
|---|---|---|
| LAN A | 10.1.0.0/24 | host-a1 eth1, ce-a eth1 |
| Access A | 203.0.113.0/30 | ce-a eth2, isp1 eth1 |
| Core | 198.51.100.0/30 | isp1 eth2, isp2 eth1 |
| Access B | 192.0.2.0/30 | isp2 eth2, ce-b eth2 |
| LAN B | 10.2.0.0/24 | host-b1 eth1, ce-b eth1 |

All links default to MTU 1500 and no Netem. The helper scripts address the three WAN links as `access-a`, `core` and `access-b`. Any of them can be impaired; the core link is the usual choice.

## Management network

Docker network `p4-mgmt`, 172.20.20.0/24. The gateway `172.20.20.1` is the lab host.
The controller reaches agents only through this network, so control traffic never crosses the WAN under test.

## Routing

- ISP routers run OSPF (area 0). The core link forms the adjacency (point-to-point). The access links and loopbacks are advertised as passive interfaces. Loopbacks are the router IDs.
- CE routers use a static default route toward their ISP router and do not run OSPF.
- The ISP does not know `10.1.0.0/24` or `10.2.0.0/24`. Without a tunnel, site A and site B cannot reach each other.
- **Baseline mode** (`wan/scripts/baseline.sh on|off|status`, or `make baseline` / `make baseline-off`) adds static routes for both LANs on each ISP router. It gives an unencrypted reference path for measurements and is reset by a redeploy.

## Reserved for the VPN teams

| Use | Range | Ends |
|---|---|---|
| Tunnel endpoints (both VPNs) | CE WAN addresses: 203.0.113.2 and 192.0.2.2 | ce-a, ce-b |
| IPsec tunnel interface | 10.99.1.0/30 | ce-a .1, ce-b .2 |
| WireGuard tunnel interface | 10.99.2.0/30 | ce-a .1, ce-b .2 |

Using separate overlay subnets lets both VPNs run side by side during comparison tests.
