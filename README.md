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

## Setup

Setup instructions for Arch Linux and Fedora are added together with the host check script.

## Documentation

| Document | Purpose |
|---|---|
| [docs/addressing.md](docs/addressing.md) | Node names, interfaces, subnets, reserved tunnel ranges |
| [docs/agent-contract.md](docs/agent-contract.md) | HTTP/JSON API between controller and agents |

## Working conventions

- Short-lived branches (`wan/...`, `agents/...`), one commit per pull request, merged into `main`.
- Commit messages follow `type(scope): summary` (`feat`, `fix`, `docs`).
- The lab is a teaching environment: keep any attack or stress traffic inside it.
