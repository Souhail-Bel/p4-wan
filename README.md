# Project 4: WAN Lab and Test Agents

Foundation for GL3 Project 4 (IPsec vs WireGuard, MTU/PMTUD optimisation).
This repo provides the parts the VPN, MTU and performance teams build on:

- **WAN lab** (`wan/`): a 2-site network with an ISP core, built with [Containerlab](https://containerlab.dev) and FRRouting. No VPN is configured here.
- **Test agents** (`agents/`): small services on each site host that run ping, iperf3 and HTTP tests across the WAN on command and return JSON results, plus a controller that drives them.

## Topology

```
host-a1 ── ce-a ── isp1 ── isp2 ── ce-b ── host-b1
 LAN A    site A    ISP core     site B    LAN B
10.1.0.0/24                              10.2.0.0/24
```

`ce-a` and `ce-b` are the customer-edge routers where the VPN tunnels terminate.
Full addressing: [docs/addressing.md](docs/addressing.md).

## Repository layout

```
docs/       addressing plan, agent API contract, VPN hand-off notes
wan/        Containerlab topology, router/host images, FRR configs, helper scripts
agents/     agent service, controller CLI, test scenarios
Makefile    one-command entry points (build, up, verify, down)
```

Directories are added by the commits that implement them.

## Quick start

Requires Docker and Containerlab (install steps for Arch Linux and Fedora are added with the host check script).

```bash
make build && make up
make verify                                             # OSPF, reachability, isolation (retries for up to a minute)
docker exec clab-p4wan-host-a1 ping -c2 10.1.0.1        # host to its edge router
docker exec clab-p4wan-isp1 ping -c2 198.51.100.2       # across the core link
make down                                               # destroy the lab
```

`make verify` should end with `All checks passed.`

Without a tunnel, only the edge routers' WAN addresses (203.0.113.2 and 192.0.2.2) can reach each other across the ISP. The two LANs stay isolated.

`make help` lists all targets. `make shell NODE=isp1` opens a shell in any node (`vtysh` gives the FRR console on routers).

### Baseline mode

`make baseline` makes the ISP routers carry both LANs, so `host-a1` and `host-b1` can talk without a tunnel. This is the unencrypted reference path for measurements. `make baseline-off` reverts it, and so does redeploying the lab.

### Link impairments

Three WAN links can be changed while the lab runs: `access-a` (ce-a to isp1), `core` (isp1 to isp2) and `access-b` (isp2 to ce-b). Changes apply to both ends of the link, so both directions are affected.

```bash
wan/scripts/set-mtu.sh core 1400                      # lower the core MTU (PMTUD tests)
wan/scripts/set-netem.sh core delay=50ms jitter=10ms loss=1% rate=100mbit
make impairments                                      # MTU and Netem per link end
make reset-links                                      # no Netem, MTU 1500 everywhere
```

- `set-netem.sh` accepts any of `delay`, `jitter` (needs `delay`), `loss` and `rate`. Each call replaces the link's previous Netem settings. Values apply per direction, so `delay=50ms` adds about 100 ms to the round trip.
- `clear-impairments.sh <link>` resets a single link.
- The routers have ICMP rate limiting turned off, so a PMTUD test sees every "fragmentation needed" message.
- Netem needs the `sch_netem` kernel module on the host. On Fedora it ships in `kernel-modules-extra` (`sudo dnf install kernel-modules-extra`). On Arch it is part of the kernel; if `modprobe sch_netem` fails right after a system update, reboot.

### Packet capture

```bash
wan/scripts/capture.sh isp1 eth2 30 icmp     # node, interface, seconds (default 30), optional tcpdump filter
```

The capture is saved as `captures/<node>-<interface>-<time>.pcap` (ignored by git) and opens in Wireshark. For a live view:

```bash
docker exec clab-p4wan-isp1 tcpdump -n -U -Z root -i eth2 -w - | wireshark -k -i -
```

## Documentation

| Document | Purpose |
|---|---|
| [docs/addressing.md](docs/addressing.md) | Node names, interfaces, subnets, reserved tunnel ranges |
| [docs/agent-contract.md](docs/agent-contract.md) | HTTP/JSON API between controller and agents |

## Working conventions

- Commit messages follow `type(scope): summary` (`feat`, `fix`, `docs`).
