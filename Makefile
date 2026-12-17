# ai-demo-triton: NVIDIA Triton Inference Server on SUSE RKE2 (AWS) or k3s (laptop).
#   make help
# Local platform development:  make all PLATFORM_DIR=../ai-demo-platform

SHELL := /bin/bash
PLATFORM_REF ?= v0.1.0
PLATFORM_DIR ?= .platform
export PLATFORM_DIR := $(abspath $(PLATFORM_DIR))
export DEMO_DIR := $(CURDIR)
P := $(PLATFORM_DIR)/lib/common.sh

.DEFAULT_GOAL := help
.PHONY: help platform platform-update prereqs config platform-up status install test lesson \
        act2 act2-report act2-clean sweep grafana uninstall down all clean

help: ## Show targets
	@awk 'BEGIN{FS=":.*## "} /^[a-zA-Z0-9_-]+:.*## /{printf "  \033[36m%-18s\033[0m %s\n",$$1,$$2}' $(MAKEFILE_LIST)

$(P):
	git clone -q --depth 1 --branch $(PLATFORM_REF) https://github.com/mak3r/ai-demo-platform.git $(PLATFORM_DIR)

platform: $(P) ## Fetch ai-demo-platform at PLATFORM_REF into .platform/

platform-update: ## Re-fetch the platform (after changing PLATFORM_REF)
	rm -rf .platform && $(MAKE) platform

prereqs: $(P) ## Check prerequisites for TARGET
	@$(MAKE) -s -C $(PLATFORM_DIR) prereqs

config: $(P) ## Show effective configuration
	@$(MAKE) -s -C $(PLATFORM_DIR) config

platform-up: $(P) ## Create the cluster (TARGET=aws|laptop)
	@$(MAKE) -s -C $(PLATFORM_DIR) up

status: $(P) ## AWS instances, uptime, cost
	@$(MAKE) -s -C $(PLATFORM_DIR) status

install: $(P) ## Install monitoring + GPU Operator (if missing) + one Triton server
	@scripts/install.sh

test: $(P) ## Assert everything works (exit non-zero on failure)
	@scripts/test.sh

lesson: $(P) ## Run one lesson's lab: make lesson L=1|2|3 (see docs/lessons/)
	@LESSON=$(L) scripts/lesson.sh

act2: $(P) ## Act 2: the same 4 clients, ONE server, dynamic batching (lesson 2)
	@scripts/act2.sh run

act2-report: $(P) ## Re-print the Act 2 tables (incl. Act 1 vs Act 2)
	@scripts/act2.sh report

act2-clean: $(P) ## Remove the Act 2 client jobs
	@scripts/act2.sh clean

sweep: $(P) ## Concurrency sweep, batching off vs on: find the knee (lesson 3)
	@scripts/sweep.sh

grafana: $(P) ## Port-forward Grafana to localhost:3000
	@scripts/grafana.sh

uninstall: $(P) ## Remove Triton (GPU Operator + monitoring stay)
	@scripts/uninstall.sh

down: $(P) ## Destroy the cluster
	@$(MAKE) -s -C $(PLATFORM_DIR) down

all: prereqs platform-up install test ## platform-up + install + test

clean: uninstall down ## uninstall + destroy the cluster
