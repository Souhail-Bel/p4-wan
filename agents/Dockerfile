# Build from the agents/ directory:  docker build -t p4-agent agents/
# p4-host comes from wan/images/host (commit 2). The packages below assume a Debian/Ubuntu
# base; adapt the RUN line if p4-host is built on something else (e.g. apk on Alpine).
FROM p4-host
RUN DEBIAN_FRONTEND=noninteractive apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends python3 iperf3 iputils-ping \
 && rm -rf /var/lib/apt/lists/*
WORKDIR /opt/agent
COPY agent/ agent/
ENV AGENT_PORT=8080
EXPOSE 8080 8000 5201
CMD ["python3", "-m", "agent"]
