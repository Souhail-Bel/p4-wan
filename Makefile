# Containerlab needs root, so CLAB defaults to "sudo containerlab".
# Running as root? Use: make up CLAB=containerlab

LAB         := p4wan
TOPO        := wan/topology.clab.yml
CLAB        ?= sudo containerlab
DOCKER      ?= docker
NODE        ?= ce-a
FRR_VERSION ?= 10.2.1

.DEFAULT_GOAL := help
.PHONY: help check-host build up down status shell verify baseline baseline-off impairments reset-links e2e deploy-baseline deploy-ipsec deploy-wireguard teardown-vpn campaign smoke-campaign

help: ## Show some help for the souls who need it
	@awk 'BEGIN {FS = ":.*## "} /^[a-z0-9-]+:.*## / {printf "  make %-13s %s\n", $$1, $$2}' $(MAKEFILE_LIST)

check-host: ## Check that this machine can run the lab
	@wan/scripts/check-host.sh

build: ## Build the router, host and agent images
	$(DOCKER) build --build-arg FRR_VERSION=$(FRR_VERSION) -t p4-router wan/images/router
	$(DOCKER) build -t p4-host wan/images/host
	$(DOCKER) build -t p4-agent agents/

up: ## Deploy the lab
	$(CLAB) deploy -t $(TOPO)

down: ## DESTROY the lab
	$(CLAB) destroy -t $(TOPO) --cleanup

status: ## List lab nodes and addresses
	$(CLAB) inspect -t $(TOPO)

shell: ## Open a shell in a node, e.g. make shell NODE=isp1
	$(DOCKER) exec -it clab-$(LAB)-$(NODE) sh

e2e: ## Run end-to-end tests against the deployed agents
	@bash agents/tests/e2e.sh

verify: ## Check OSPF, reachability and site isolation..
	@LAB=$(LAB) wan/scripts/verify.sh

baseline: ## Let the ISP carry the LANs (unencrypted reference path)
	@LAB=$(LAB) wan/scripts/baseline.sh on

baseline-off: ## Back to isolated LANs ( tunnels only ;) )
	@LAB=$(LAB) wan/scripts/baseline.sh off

impairments: ## Show MTU and Netem settings of the WAN links
	@LAB=$(LAB) wan/scripts/show-impairments.sh

deploy-baseline: ## Strategy 1: Deploy unencrypted baseline reference path
	@LAB=$(LAB) wan/scripts/deploy-strategy.sh baseline

deploy-ipsec: ## Strategy 2: Deploy IPsec/IKEv2 (StrongSwan ESP) site-to-site VPN
	@LAB=$(LAB) wan/scripts/deploy-strategy.sh ipsec

deploy-wireguard: ## Strategy 3: Deploy WireGuard (wg0) site-to-site VPN
	@LAB=$(LAB) wan/scripts/deploy-strategy.sh wireguard

teardown-vpn: ## Cleanly strip active VPN tunnels/policies and restore site isolation
	@LAB=$(LAB) wan/scripts/teardown-vpn.sh

campaign: ## Run full automated matrix campaign (strategies x impairment profiles)
	python3 agents/controller/campaign.py

smoke-campaign: ## Run fast smoke test campaign (1 quick iteration per matrix cell)
	python3 agents/controller/campaign.py --smoke

reset-links: ## Remove Netem and restore MTU 1500 on all WAN links
	@LAB=$(LAB) wan/scripts/clear-impairments.sh
