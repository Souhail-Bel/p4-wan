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
wan/        Containerlab topology, router/host images, FRR configs (eventually strongSwan+WireGuard), helper scripts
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

## Documentation

| Document | Purpose |
|---|---|
| [docs/addressing.md](docs/addressing.md) | Node names, interfaces, subnets, reserved tunnel ranges |
| [docs/agent-contract.md](docs/agent-contract.md) | HTTP/JSON API between controller and agents |

## Working conventions

- Commit messages follow `type(scope): summary` (`feat`, `fix`, `docs`).
