# Build after p4-host: make build
FROM p4-host
WORKDIR /opt/agent
COPY agent/ agent/
ENV AGENT_PORT=8080
EXPOSE 8080 8000 5201
CMD ["python3", "-m", "agent"]
