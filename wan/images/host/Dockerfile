# Site host image: traffic tools and Python for the test agents.
FROM alpine:3.22

RUN apk add --no-cache bash curl iperf3 iproute2 iproute2-tc iputils \
    py3-pip python3 tcpdump

# Keep the container running; the agent image built on this one sets its own CMD.
CMD ["tail", "-f", "/dev/null"]
