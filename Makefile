# Catalog developer tasks. Components are JIT-vendored (never committed) and the
# catalog-wide version overlay is applied after each pull.

OVERLAY     := overlays/catalog-versions.tf
COMPONENTS  := $(notdir $(patsubst %/,%,$(wildcard components/terraform/*/)))

# Floci local-emulator dev loop (see docs/floci-local.md). COMPONENT/STACK are
# overridable: `make floci-plan COMPONENT=vpc STACK=core-use1-sandbox`.
FLOCI_OVERLAY := overlays/floci-provider.tf
FLOCI_IMAGE   := floci/floci:latest
COMPONENT     ?= vpc-flow-logs-bucket
STACK         ?= core-use1-sandbox

.PHONY: help tools vendor lint validate floci-up floci-down floci-plan

help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | \
	  awk 'BEGIN{FS=":.*?## "}{printf "  %-12s %s\n", $$1, $$2}'

tools: ## Install the pinned toolchain (Terraform + OpenTofu) from .tool-versions
	@atmos toolchain install

vendor: tools ## JIT-vendor every component and apply the version overlay
	@for c in $(COMPONENTS); do \
	  echo "==> vendoring $$c"; \
	  atmos vendor pull -c $$c; \
	  cp $(OVERLAY) components/terraform/$$c/catalog-versions_override.tf; \
	done

lint: ## Run the deterministic version-policy lint
	@./scripts/check-versions.sh

validate: tools ## Validate Atmos stacks
	@atmos validate stacks

floci-up: ## Start the Floci local AWS emulator on http://localhost:4566
	@docker run -d --rm --name floci -p 4566:4566 $(FLOCI_IMAGE) >/dev/null
	@echo "floci listening on http://localhost:4566 (make floci-down to stop)"

floci-down: ## Stop the Floci emulator
	@docker stop floci >/dev/null 2>&1 || true

floci-plan: tools ## Vendor COMPONENT, swap in the Floci provider, and plan against Floci
	@echo "==> vendoring $(COMPONENT)"
	@atmos vendor pull -c $(COMPONENT)
	@cp $(OVERLAY) components/terraform/$(COMPONENT)/catalog-versions_override.tf
	@echo "==> replacing the Cloud Posse assume-role provider with the Floci provider"
	@rm -f components/terraform/$(COMPONENT)/provider.tf \
	       components/terraform/$(COMPONENT)/providers.tf
	@cp $(FLOCI_OVERLAY) components/terraform/$(COMPONENT)/floci-provider.tf
	@echo "==> planning $(COMPONENT) in $(STACK) against Floci"
	@AWS_ACCESS_KEY_ID=test AWS_SECRET_ACCESS_KEY=test AWS_REGION=us-east-1 \
	  AWS_ENDPOINT_URL=http://localhost:4566 \
	  atmos terraform plan $(COMPONENT) -s $(STACK)
