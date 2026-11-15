# Project 4: WAN Lab and Test Agents


<div align="center">
 
![Containerlab](https://img.shields.io/badge/Containerlab-WAN_Lab-2EA44F?style=for-the-badge&logo=linuxcontainers&logoColor=white)
![FRRouting](https://img.shields.io/badge/FRRouting-OSPF-00599C?style=for-the-badge&logo=gnubash&logoColor=white)
![Docker](https://img.shields.io/badge/Docker-2496ED?style=for-the-badge&logo=docker&logoColor=white)
![Linux](https://img.shields.io/badge/Linux-x86__64-FCC624?style=for-the-badge&logo=linux&logoColor=black)
![WireGuard](https://img.shields.io/badge/WireGuard-88171A?style=for-the-badge&logo=wireguard&logoColor=white)
![IPsec](https://img.shields.io/badge/IPsec-VPN-4B5563?style=for-the-badge&logo=shieldsdotio&logoColor=white)

</div>

Foundation for GL3 Project 4 (IPsec vs WireGuard, MTU/PMTUD optimisation).
This repo provides the parts the VPN, MTU and performance teams build on:


- **WAN lab** (`wan/`): a 2-site network with an ISP core, built with [Containerlab](https://containerlab.dev) and FRRouting. No VPN is configured here.
- **Test agents** (`agents/`): small services on each site host that run ping, iperf3 and HTTP tests across the WAN on command and return JSON results, plus a controller that drives them.

<div align="center">
 
[Topology](#topology) • [Setup](#setup) • [Quick start](#quick-start) • [Documentation](#documentation) • [Verification](#full-verification-cycle)

</div>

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

The lab needs a Linux machine (x86_64) with Docker, Containerlab, `make` and `git`. The steps below follow the official install pages for [Docker](https://docs.docker.com/engine/install/) and [Containerlab](https://containerlab.dev/install/), which are the reference if a step fails.

### Arch Linux

```bash
sudo pacman -Syu                                  # never install on a partially upgraded system; reboot if the kernel changed
sudo pacman -S docker docker-buildx make git
sudo systemctl enable --now docker.service
sudo usermod -aG docker "$USER"                   # then log out and back in
yay -S containerlab-bin                           # AUR package, x86_64 only
sudo pacman -S wireshark-qt                       # optional, to open captures
```

No AUR helper? Build the package by hand:

```bash
sudo pacman -S --needed base-devel git
git clone https://aur.archlinux.org/containerlab-bin.git
cd containerlab-bin && makepkg -si
```

### Fedora

```bash
sudo dnf install make git

# Docker Engine, from Docker's repository
sudo dnf config-manager addrepo --from-repofile https://download.docker.com/linux/fedora/docker-ce.repo
sudo dnf install docker-ce docker-ce-cli containerd.io docker-buildx-plugin
sudo systemctl enable --now docker
sudo usermod -aG docker "$USER"                   # then log out and back in

# Containerlab, from its repository
sudo tee /etc/yum.repos.d/netdevops.fury.site_yum_.repo <<'EOF'
[netdevops.fury.site_yum_]
name=Containerlab
baseurl=https://netdevops.fury.site/yum/
enabled=1
gpgcheck=0
EOF
sudo dnf install containerlab

# Fedora's default kernel package has no Netem (delay and loss); this one does
sudo dnf install kernel-modules-extra
sudo modprobe sch_netem                           # reboot if this fails right after a kernel update

sudo dnf install wireshark                        # optional, to open captures
```

Containerlab's repository is unsigned (`gpgcheck=0` is what its documentation uses). To avoid that, install the `.rpm` from the [GitHub releases page](https://github.com/srl-labs/containerlab/releases) instead.

### Both distributions

Members of the `docker` group have root-equivalent access to the machine. That is how Docker works, but keep it in mind on a shared computer.

After logging back in, check the machine:

```bash
make check-host
```

It reports missing software, missing kernel modules and a clashing Docker network, and prints the command that fixes each. A problem marked `FAIL` stops the lab from starting. A `WARN` only disables one feature (for example Netem or WireGuard).

## Quick start

```bash
make build && make up
make verify                                             # OSPF, reachability, isolation (retries for up to a minute)
docker exec clab-p4wan-host-a1 ping -c2 10.1.0.1        # host to its edge router
docker exec clab-p4wan-isp1 ping -c2 198.51.100.2       # across the core link
make down                                               # destroy the lab
```

`make verify` should end with `All checks passed.`

Without a tunnel, only the edge routers' WAN addresses (203.0.113.2 and 192.0.2.2) can reach each other across the ISP. The two LANs stay isolated.

`make help` lists all targets. `make shell NODE=isp1` opens a shell in any node (`vtysh` gives the FRR console on routers). After changing a Dockerfile, run `make build` and redeploy: Containerlab does not rebuild images.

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
- Netem needs the `sch_netem` kernel module on the host (see Setup for Fedora). On Arch it is part of the kernel; if `modprobe sch_netem` fails right after a system update, reboot.

### Packet capture

```bash
wan/scripts/capture.sh isp1 eth2 30 icmp     # node, interface, seconds (default 30), optional tcpdump filter
```

The capture is saved as `captures/<node>-<interface>-<time>.pcap` (ignored by git) and opens in Wireshark. For a live view:

```bash
docker exec clab-p4wan-isp1 tcpdump -n -U -Z root -i eth2 -w - | wireshark -k -i -
```

## Troubleshooting

`make check-host` finds most of these. For the rest:

- **`permission denied` on `docker.sock`:** your user is not in the `docker` group yet. Run `sudo usermod -aG docker "$USER"`, then log out and back in (`newgrp docker` fixes only the current shell).
- **`make up` says `pull access denied for p4-router`:** the images are not built. Run `make build` first.
- **`make build` cannot pull the FRR image:** the registry may be blocked or the tag gone. Try another one: `make build FRR_VERSION=<tag>` (tags are listed on [quay.io/frrouting/frr](https://quay.io/repository/frrouting/frr)).
- **`make up` fails with `Pool overlaps with other one on this address space`:** another Docker network uses part of `172.20.20.0/24`. `make check-host` names it. Stop whatever uses it, or choose another management subnet in `wan/topology.clab.yml`.
- **`Segmentation fault` when running `containerlab` on Fedora:** SELinux blocks the binary. Label it with `sudo semanage fcontext -a -t textrel_shlib_t $(which containerlab)` followed by `sudo restorecon $(which containerlab)`. A broader alternative is `sudo setsebool -P selinuxuser_execmod 1`.
- **`Specified qdisc kind is unknown` from `set-netem.sh`:** the `sch_netem` module is missing. See Setup (Fedora) or the note under Link impairments (Arch).
- **`make verify` fails on OSPF:** it already waits a minute after `make up`. If it still fails, run `docker exec clab-p4wan-isp1 vtysh -c "show ip ospf neighbor"` and `docker logs clab-p4wan-isp1`.
- **A leftover lab is in the way:** `make down`, then `make up`.

## Documentation

| Document | Purpose |
|---|---|
| [docs/addressing.md](docs/addressing.md) | Node names, interfaces, subnets, reserved tunnel ranges |
| [docs/agent-contract.md](docs/agent-contract.md) | HTTP/JSON API between controller and agents |
| [agents/README.md](agents/README.md) | Building, running and testing the agent services |
| [docs/vpn-handoff.md](docs/vpn-handoff.md) | What the IPsec and WireGuard teams build on, and how to add their software |

## Full verification cycle
```bash
# 0. Repo and host
make help                             # lists check-host, impairments, reset-links, ...
make check-host                       # no FAIL; WARN for wireguard/esp4/xfrm_user is fine for now

# 1. Lab up
make build && make up
make verify                           # ends with "All checks passed."
docker exec clab-p4wan-isp1 vtysh -c "show ip ospf neighbor"   # one neighbour, Full, no warning lines
docker exec clab-p4wan-host-a1 ping -c2 10.1.0.1               # works
docker exec clab-p4wan-isp1 ping -c2 198.51.100.2              # works
docker exec clab-p4wan-host-a1 ping -c2 -W2 10.2.0.10          # must FAIL (100% loss): LANs are isolated

# 2. Baseline mode
make baseline
docker exec clab-p4wan-host-a1 ping -c3 10.2.0.10              # works, about 1 ms
make verify                           # passes, now including the LAN A <-> LAN B checks

# 3. Impairments
wan/scripts/set-netem.sh core delay=50ms
docker exec clab-p4wan-host-a1 ping -c3 10.2.0.10              # about 100 ms (50 ms each way)
wan/scripts/set-mtu.sh core 1400
make impairments                      # core shows 1400 on isp1:eth2 and isp2:eth1, plus delay 50ms
docker exec clab-p4wan-host-a1 ping -M do -c2 -s 1372 10.2.0.10   # works (1400-byte packet)
docker exec clab-p4wan-host-a1 ping -M do -c2 -s 1373 10.2.0.10   # fails: "Frag needed ... mtu = 1400"
make reset-links
make impairments                      # everything 1500, no netem

# 4. Packet capture
docker exec clab-p4wan-host-a1 ping -c 20 -i 0.5 10.2.0.10 >/dev/null &
wan/scripts/capture.sh isp1 eth2 6 icmp
wait
ls -l captures/                       # one .pcap, bigger than 24 bytes

# 5. Back to clean
make baseline-off
docker exec clab-p4wan-host-a1 ping -c2 -W2 10.2.0.10          # fails again
make verify                           # passes
make down
docker ps --filter name=clab-p4wan    # no containers left
```

## Working conventions

- Commit messages follow `type(scope): summary` (`feat`, `fix`, `docs`).
