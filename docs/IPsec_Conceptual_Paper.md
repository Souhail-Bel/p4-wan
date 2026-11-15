# IPsec in the `p4-wan` Emulation Architecture: Advantages, Implementation, and Benchmarking Methodology

**Project:** `p4-wan` | **Scope:** `wan/`, `agents/`, and `docs/`

---

## Abstract

Interconnecting enterprise branch sites across multi-provider Wide Area Networks (WANs) requires security mechanisms that ensure confidentiality, integrity, and mutual authentication without modifying end-host applications. This conceptual paper examines the integration of Internet Protocol Security (IPsec) within the `p4-wan` emulation and evaluation testbed. First, we analyze the architectural and cryptographic advantages of network-layer IPsec protection, emphasizing control- and data-plane separation, authenticated encryption, and kernel-space packet processing. Second, we detail a modular implementation aligned with the `p4-wan` Containerlab topology (`wan/topology.clab.yml`), FRRouting control plane (`wan/configs/`), and lifecycle orchestration scripts (`wan/scripts/`). Third, we formalize a reproducible benchmarking methodology leveraging the distributed `agents/` framework and predefined scenario workloads to quantify latency overhead, throughput efficiency, path MTU behavior, and gateway saturation under controlled WAN impairments.

---

## 1. Introduction

Modern enterprise WAN deployments routinely span multiple independent transit providers to achieve path diversity and resilience. Because intermediate carrier networks remain outside the administrative control of the communicating sites, traffic traversing these links is exposed to passive eavesdropping, packet injection, and route manipulation. Within the `p4-wan` project, virtual private network (VPN) strategies are evaluated over a deterministic emulated multi-ISP testbed (`wan/`) paired with a decoupled measurement plane (`agents/`), following the architectural interfaces specified in `docs/addressing.md` and `docs/vpn-handoff.md`.

Among standardized tunneling protocols, IPsec ([1]) provides a mature, standards-based framework operating directly at Layer 3. Understanding both its structural benefits and its operational interactions with dynamic routing, path maximum transmission unit (MTU) discovery, and link impairments is essential for rigorous comparative evaluation in `p4-wan`.

---

## 2. Advantages of IPsec in Multi-ISP WAN Environments

Unlike transport-layer security (TLS) or application-specific encryption, IPsec protects entire IP datagrams between security gateways. This architectural placement yields several fundamental advantages for site-to-site WAN interconnection.

### 2.1 Application Transparency and Protocol Agnosticism

When operating in tunnel mode with Encapsulating Security Payload (ESP, [2]), IPsec encapsulates the complete original IP packet inside a new outer IP header. Consequently, all upper-layer protocols—including TCP bulk transfers, latency-sensitive UDP streams, ICMP diagnostics, and dynamic routing sessions—are secured transparently without requiring modifications to applications or network stacks on site hosts (`wan/images/host/Dockerfile`).

### 2.2 Separation of Control and Data Planes

IPsec cleanly decouples key management from per-packet cryptographic processing:

- **Control Plane (IKEv2):** The Internet Key Exchange Version 2 protocol ([5]) handles mutual peer authentication, Security Association (SA) negotiation, dead-peer detection, and automated periodic key rotation (*rekeying*) asynchronously in user space.
- **Data Plane (ESP / XFRM):** Once SAs are installed, packet encapsulation, encryption, and integrity verification execute synchronously on a per-packet basis without control-plane intervention.

### 2.3 Cryptographic Guarantees and Anti-Replay Protection

Modern IPsec profiles ([6]) rely on Authenticated Encryption with Associated Data (AEAD) ciphers such as AES-GCM and ChaCha20-Poly1305. AEAD primitives compute confidentiality and an Integrity Check Value (ICV) in a single cryptographic pass, reducing processing latency while authenticating both the ESP header and the encrypted payload. Combining IKEv2 ephemeral Diffie-Hellman exchanges provides Perfect Forward Secrecy (PFS), ensuring past sessions remain protected even if long-term identity credentials are later compromised. Furthermore, monotonic ESP sequence numbers verified against a sliding receiver window prevent packet replay attacks across transit links.

### 2.4 Kernel-Space Execution and Transit Compatibility

On Linux-based gateways, IPsec data-plane transformations are executed directly inside the kernel `XFRM` subsystem. Packets traverse the Security Policy Database (SPD) and Security Association Database (SAD) without user-space context switches, leveraging hardware cryptographic extensions (such as AES-NI) and NIC offloading where available. In addition, UDP encapsulation of ESP packets on port 4500 ([3]) enables seamless traversal across intermediate Network Address Translation (NAT) devices while maintaining carrier independence.

**Table 1:** Architectural and cryptographic properties of IPsec for multi-ISP WAN deployment.

| Technical Dimension | IPsec Mechanism | Operational Benefit in WAN |
| :--- | :--- | :--- |
| Encapsulation Layer | Layer 3 IP-in-IP via ESP tunnel mode [2] | Uniform protection for all IP traffic and routing protocols |
| Authenticated Encryption | AEAD suites (AES-GCM, ChaCha20-Poly1305) [6] | Single-pass confidentiality, integrity, and tamper detection |
| Key Lifecycle | IKEv2 with ephemeral Diffie-Hellman (PFS) [5] | Automated non-disruptive rekeying and forward secrecy |
| Data-Plane Execution | Linux kernel `XFRM` (SAD and SPD) | Low-jitter forwarding without user-space packet copies |
| Transit Traversal | UDP encapsulation (NAT-T, port 4500) [3] | Carrier-agnostic operation across middleboxes and NATs |

---

## 3. Implementation of IPsec in the `p4-wan` System

The `p4-wan` repository separates network topology emulation (`wan/`) from active traffic orchestration (`agents/`). Integrating IPsec into this architecture requires terminating tunnels on the customer-edge gateways while preserving clean handoff boundaries defined in `docs/vpn-handoff.md`.

### 3.1 Reference Topology and Gateway Termination

As defined in `wan/topology.clab.yml` and `docs/addressing.md`, the emulated WAN connects two customer-edge routers, `ce-a` and `ce-b`, across two independent transit routers, `isp1` and `isp2`. Router nodes are built from `wan/images/router/Dockerfile` running FRRouting daemons (`wan/images/router/daemons`), whereas site endpoints use `wan/images/host/Dockerfile`.

```text
  [Site-A Host] --- [ ce-a ] ===+=== [ isp1 ] ===+=== [ ce-b ] --- [Site-B Host]
  (<SITE-A_LAN>)   (FRR/XFRM)   |                |   (FRR/XFRM)    (<SITE-B_LAN>)
                                +=== [ isp2 ] ===+
                       <========= IPsec ESP Tunnel =========>
                         <CE-A_WAN_IP> <-----> <CE-B_WAN_IP>
```
**Figure 1:** Placement of the site-to-site IPsec ESP tunnel across the `p4-wan` multi-ISP underlay topology.

IPsec tunnels terminate on `ce-a` and `ce-b`. The transit nodes `isp1` and `isp2` operate strictly as an untrusted underlay, forwarding outer ESP packets (IP protocol 50, or UDP port 4500 under NAT-T) between `<CE-A_WAN_IP>` and `<CE-B_WAN_IP>` without visibility into the private prefixes `<SITE-A_LAN>` and `<SITE-B_LAN>`.

### 3.2 Control-Plane Modes and FRRouting Integration

On `ce-a` and `ce-b`, an IKEv2 user-space daemon programs the Linux kernel `XFRM` state using either of two deployment models:

1. **Policy-Based IPsec:** IKEv2 installs matching traffic selectors (`<SITE-A_LAN> ↔ <SITE-B_LAN>`) directly into the kernel SPD. Outbound packets matching the policy are intercepted and encapsulated according to the negotiated SAD entry.
2. **Route-Based IPsec (`xfrm` / `vti` Interfaces):** Virtual tunnel interfaces bound to an interface identifier (`if_id`) are instantiated on `ce-a` and `ce-b`. FRRouting configurations (`wan/configs/ce-a/frr.conf` and `wan/configs/ce-b/frr.conf`) establish dynamic routing adjacencies over the virtual tunnel interface, enabling automated prefix advertisement and failover across `isp1` and `isp2`.

### 3.3 Orchestration Lifecycle in `wan/scripts/`

To maintain deterministic test execution via the root `Makefile` and `docs/vpn-handoff.md` contract, IPsec lifecycle management is encapsulated within the existing `wan/scripts/` tooling:

- **Deployment (`wan/scripts/deploy-strategy.sh`):** Sources shared helpers from `wan/scripts/lib.sh`, renders peer configurations on `ce-a` and `ce-b`, establishes IKEv2/XFRM SAs, configures virtual interfaces, and converges FRR routes.
- **Verification (`wan/scripts/verify.sh` and `wan/scripts/check-host.sh`):** Confirms active IKE and Child SAs, checks non-zero ESP packet counters, and validates end-to-end host reachability before test execution begins.
- **Teardown (`wan/scripts/teardown-vpn.sh`):** Terminates IKEv2 sessions, flushes kernel `XFRM` states and policies, and removes virtual tunnel interfaces so subsequent baseline or alternative VPN runs start from an uncontaminated state.

### 3.4 MTU Overhead, Fragmentation Avoidance, and PMTUD

Tunnel-mode ESP introduces per-packet encapsulation overhead consisting of an outer IPv4 header (20 bytes), ESP header (8 bytes), initialization vector (8–16 bytes), block/alignment padding, ESP trailer (2 bytes), and AEAD ICV (16 bytes), totaling 50–74 bytes (plus 8 bytes when UDP NAT-T encapsulation is active). If inner packets exceed the reduced path capacity, IP fragmentation degrades gateway throughput and triggers Path MTU Discovery (PMTUD) black holes ([4]). Within `p4-wan`, `wan/scripts/set-mtu.sh` configures tunnel interface MTUs according to:

```text
MTU_tunnel = MTU_underlay - Overhead_IPsec        (1)
```

In tandem, TCP Maximum Segment Size (MSS) clamping is enforced on `ce-a` and `ce-b` so TCP endpoints negotiate segment sizes that fit cleanly inside encrypted ESP frames without outer fragmentation.

**Table 2:** Mapping of `p4-wan` repository components to IPsec implementation functions.

| Repository Artifact | Role in IPsec Integration |
| :--- | :--- |
| `wan/topology.clab.yml` | Defines `ce-a`, `ce-b`, `isp1`, `isp2`, and host containers |
| `wan/configs/ce-{a,b}/frr.conf` | Configures underlay transit routing and overlay routing across tunnel interfaces |
| `wan/scripts/deploy-strategy.sh` | Instantiates IKEv2/XFRM policies, SAs, and virtual tunnel interfaces |
| `wan/scripts/teardown-vpn.sh` | Flushes `XFRM` state/policy tables and restores clean baseline routing |
| `wan/scripts/set-mtu.sh` | Adjusts link and tunnel MTUs to prevent post-encryption fragmentation |
| `wan/scripts/verify.sh` | Validates SA establishment and encrypted forwarding across the WAN |
| `docs/vpn-handoff.md` | Defines interface conventions between WAN emulation and VPN scripts |

---

## 4. Benchmarking Methodology in `p4-wan`

Evaluating IPsec in an emulated WAN requires isolating cryptographic and encapsulation costs from underlying link dynamics. The `p4-wan` testbed supports reproducible, automated experimentation through its distributed agent subsystem (`agents/`) and impairment scripts (`wan/scripts/`).

### 4.1 Distributed Measurement Architecture (`agents/`)

As specified in `docs/agents.md` and `docs/agent-contract.md`, traffic generation and telemetry collection are orchestrated out-of-band from the WAN data plane:

- **Campaign Controller (`agents/controller/p4ctl.py`, `campaign.py`):** Reads target endpoints from `agents/controller/agents.yml` and executes declarative YAML scenario definitions across site hosts.
- **Host Agent Service (`agents/agent/server.py`, `jobs.py`, `payload.py`):** Exposes an HTTP control API inside host containers to schedule active measurement jobs and return structured JSON telemetry.
- **Workload Runners (`agents/agent/runners/`):** Three specialized runners capture complementary network metrics: `ping.py` (ICMP round-trip latency, jitter, and packet loss), `iperf3.py` (single- and multi-stream TCP/UDP goodput and TCP retransmissions), and `http.py` (application-layer Time-to-First-Byte and object transfer latency).

### 4.2 Differential Baseline-versus-IPsec Protocol

To attribute performance variations accurately, every benchmark campaign executes two paired phases under identical WAN conditions:

1. **Unencrypted Baseline (`wan/scripts/baseline.sh`):** Following `teardown-vpn.sh` and `clear-impairments.sh`, the workload suite runs over cleartext routing between Site A and Site B to record reference metrics (`RTT_base`, `Goodput_base`).
2. **Encrypted IPsec Evaluation (`wan/scripts/deploy-strategy.sh`):** The IPsec tunnel is deployed with a fixed cipher suite (e.g., AES-128-GCM or ChaCha20-Poly1305) and evaluated both on unimpaired links and under WAN profiles from `wan/profiles.yaml` applied via `apply-profile.sh` and `set-netem.sh`.

Comparative evaluation centers on normalized latency penalty (`ΔRTT`) and goodput efficiency (`η`):

```text
ΔRTT = RTT_IPsec - RTT_base ,    η = Goodput_IPsec / Goodput_base        (2)
```

These primary metrics are complemented by the underlay byte-amplification ratio (ESP bytes observed on `isp1`/`isp2` divided by inner payload bytes) and gateway CPU utilization on `ce-a` and `ce-b`.

### 4.3 Scenario-Driven Evaluation Workloads (`agents/scenarios/`)

The four declarative scenarios in `agents/scenarios/` map directly to distinct operational regimes of an IPsec deployment:

- **Nominal Cryptographic Overhead (`agents/scenarios/baseline.yml`):** Measures pure encapsulation and encryption cost on unimpaired links across varying payload sizes and parallel `iperf3` streams.
- **Impaired Links and Path Failover (`agents/scenarios/degradation.yml`):** Uses `wan/scripts/set-netem.sh` (inspected via `show-impairments.sh`) to inject delay, jitter, and packet loss, quantifying interactions between ESP anti-replay windows, TCP congestion control, and `isp1 → isp2` rerouting convergence.
- **MTU and PMTUD Verification (`agents/scenarios/mtu-pmtud.yml`):** Sweeps packet sizes with the Don't Fragment (DF) bit set to verify that `wan/scripts/set-mtu.sh` eliminates silent packet drops and fragmentation across the tunnel.
- **Gateway Capacity and Rekeying Stress (`agents/scenarios/tunnel-limits.yml`):** Drives high-concurrency TCP/UDP flows and HTTP request bursts to identify Linux `XFRM` CPU saturation thresholds on `ce-a`/`ce-b` and observe traffic stability during IKEv2 rekeying intervals.

### 4.4 Packet-Level Auditing and Regression Validation

During benchmark runs, `wan/scripts/capture.sh` records synchronized packet traces on internal LAN interfaces and external transit interfaces (`isp1`/`isp2`). Trace inspection verifies that no plaintext payload leaks onto transit links, confirms Security Parameter Index (SPI) continuity, and checks the IP Don't Fragment and More Fragments flags to confirm zero post-encryption fragmentation. End-to-end testbed integrity is verified using `agents/tests/e2e.sh` and the unit test suite (`agents/tests/test_*.py`).

**Table 3:** Alignment of `agents/scenarios/` workloads, WAN control scripts, and IPsec metrics.

| Scenario File | WAN Control Scripts | Active Runners | Target IPsec Metrics |
| :--- | :--- | :--- | :--- |
| `baseline.yml` | `clear-impairments.sh`, `deploy-strategy.sh` | `ping.py`, `iperf3.py`, `http.py` | `ΔRTT`, goodput efficiency (`η`), baseline `XFRM` CPU cost |
| `degradation.yml` | `apply-profile.sh`, `set-netem.sh`, `show-impairments.sh` | `ping.py`, `iperf3.py` | Loss/jitter resilience, ESP anti-replay, `isp1 ↔ isp2` failover time |
| `mtu-pmtud.yml` | `set-mtu.sh`, `capture.sh` | `ping.py` (DF), `iperf3.py` | Effective tunnel MTU, fragmentation rate, PMTUD correctness |
| `tunnel-limits.yml` | `deploy-strategy.sh`, `verify.sh`, `capture.sh` | `iperf3.py`, `http.py` | Gateway saturation throughput, IKEv2 rekeying impact under load |

---

## 5. Conclusion

Integrating IPsec into the `p4-wan` testbed establishes a rigorous foundation for evaluating standards-based network-layer security across multi-provider WAN topologies. By pairing user-space IKEv2 key management with Linux kernel `XFRM` packet processing, FRRouting dynamic path control on `ce-a` and `ce-b`, and explicit MTU calibration, the architecture achieves transparent end-to-end encryption without sacrificing routing flexibility. Combined with the differential baseline methodology and declarative scenarios in `agents/scenarios/`, `p4-wan` enables reproducible quantification of IPsec performance trade-offs under realistic WAN conditions.

---

## References

1. S. Kent and K. Seo, "Security Architecture for the Internet Protocol," IETF RFC 4301, Dec. 2005.
2. S. Kent, "IP Encapsulating Security Payload (ESP)," IETF RFC 4303, Dec. 2005.
3. A. Huttunen, B. Swander, V. Volpe, L. DiBurro, and M. Stenberg, "UDP Encapsulation of IPsec ESP Packets," IETF RFC 3948, Jan. 2005.
4. M. Mathis and J. Heffner, "Packetization Layer Path MTU Discovery," IETF RFC 4821, Mar. 2007.
5. C. Kaufman, P. Hoffman, Y. Nir, P. Eronen, and T. Kivinen, "Internet Key Exchange Protocol Version 2 (IKEv2)," IETF RFC 7296, Oct. 2014.
6. P. Wouters, D. Migault, J. Mattsson, Y. Nir, and T. Kivinen, "Cryptographic Algorithm Implementation Requirements and Usage Guidance for Encapsulating Security Payload (ESP) and Authentication Header (AH)," IETF RFC 8221, Oct. 2017.