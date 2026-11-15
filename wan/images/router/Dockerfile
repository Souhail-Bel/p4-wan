# Router image: FRRouting plus the tools used by the lab scripts.
# Override the version with: make build FRR_VERSION=<tag>
ARG FRR_VERSION=10.2.1
FROM quay.io/frrouting/frr:${FRR_VERSION}

# tc (Netem, MTU tests), ping with -M do (PMTUD), tcpdump (captures),
# StrongSwan (IPsec/IKEv2), WireGuard tools (wg/wg-quick), and iptables (TCP MSS clamping)
RUN apk add --no-cache iproute2 iproute2-tc iputils tcpdump strongswan wireguard-tools iptables

# Enable only what the lab uses: zebra, OSPF and static routes.
COPY --chown=frr:frr daemons /etc/frr/daemons

# vtysh reads this file on every start and warns when it is missing.
RUN echo "service integrated-vtysh-config" > /etc/frr/vtysh.conf \
    && chown frr:frr /etc/frr/vtysh.conf \
    && chmod 640 /etc/frr/vtysh.conf
