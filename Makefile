# Catalog developer tasks. Components are JIT-vendored (never committed) and the
# catalog-wide version overlay is applied after each pull.

OVERLAY      := overlays/catalog-versions.tf
TOFU_OVERLAY := overlays/opentofu.tofu
# Legacy vendored components (those with a component.yaml); catalog-owned ones
# live under aws/, azure/ and gcp/ and are committed.
COMPONENTS   := $(notdir $(patsubst %/component.yaml,%,$(wildcard components/terraform/*/component.yaml)))

# Single-account "sandbox" dev loop (see docs/sandbox.md). Swaps the Cloud Posse
# assume-role provider for a plain provider using your ambient AWS credentials.
SANDBOX_OVERLAY := overlays/sandbox-provider.tf

# Floci local-emulator dev loop (see docs/floci-local.md). COMPONENT/STACK are
# overridable: `make floci-plan COMPONENT=vpc STACK=core-use1-sandbox`.
FLOCI_OVERLAY := overlays/floci-provider.tf
FLOCI_IMAGE   := floci/floci:latest
COMPONENT     ?= vpc-flow-logs-bucket
STACK         ?= core-use1-sandbox

.PHONY: help tools vendor lint govcheck drift validate sandbox-plan floci-up floci-down floci-plan

help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | \
	  awk 'BEGIN{FS=":.*?## "}{printf "  %-12s %s\n", $$1, $$2}'

tools: ## Optional: pre-install the pinned engines (Atmos otherwise auto-installs on first use)
	@atmos toolchain install

vendor: ## JIT-vendor every legacy component and apply the version overlays
	@for c in $(COMPONENTS); do \
	  echo "==> vendoring $$c"; \
	  atmos vendor pull -c $$c; \
	  cp $(OVERLAY) components/terraform/$$c/catalog-versions_override.tf; \
	  cp $(TOFU_OVERLAY) components/terraform/$$c/opentofu_override.tofu; \
	done

lint: ## Run the deterministic version-policy lint and its tests (offline)
	@./scripts/check-versions.sh
	@./scripts/test-check-versions.sh

govcheck: ## EXECUTE the legacy override merge on both engines and assert AWS resolves inside the overlay (needs network, no AWS account)
	@./scripts/check-override-merge.sh

drift: ## Report whether any pinned upstream component version is behind latest (needs network)
	@./scripts/check-upstream-versions.sh

validate: ## Validate Atmos stacks
	@atmos validate stacks

sandbox-plan: ## Single-account plan: vendor COMPONENT, swap to a plain provider (no assume-role), plan against your AWS account. Pass STACK=plat-use1-sandbox.
	@echo "==> vendoring $(COMPONENT)"
	@atmos vendor pull -c $(COMPONENT)
	@cp $(OVERLAY) components/terraform/$(COMPONENT)/catalog-versions_override.tf
	@cp $(TOFU_OVERLAY) components/terraform/$(COMPONENT)/opentofu_override.tofu
	@echo "==> replacing the Cloud Posse assume-role provider with the single-account provider"
	@rm -f components/terraform/$(COMPONENT)/provider.tf \
	       components/terraform/$(COMPONENT)/providers.tf
	@cp $(SANDBOX_OVERLAY) components/terraform/$(COMPONENT)/sandbox-provider.tf
	@echo "==> planning $(COMPONENT) in $(STACK) against your AWS account (region $${AWS_REGION:-from stack var})"
	@atmos terraform plan $(COMPONENT) -s $(STACK)

floci-up: ## Start the Floci local AWS emulator on http://localhost:4566
	@docker run -d --rm --name floci -p 4566:4566 $(FLOCI_IMAGE) >/dev/null
	@echo "floci listening on http://localhost:4566 (make floci-down to stop)"

floci-down: ## Stop the Floci emulator
	@docker stop floci >/dev/null 2>&1 || true

floci-plan: ## Vendor COMPONENT, swap in the Floci provider, and plan against Floci
	@echo "==> vendoring $(COMPONENT)"
	@atmos vendor pull -c $(COMPONENT)
	@cp $(OVERLAY) components/terraform/$(COMPONENT)/catalog-versions_override.tf
	@cp $(TOFU_OVERLAY) components/terraform/$(COMPONENT)/opentofu_override.tofu
	@echo "==> replacing the Cloud Posse assume-role provider with the Floci provider"
	@rm -f components/terraform/$(COMPONENT)/provider.tf \
	       components/terraform/$(COMPONENT)/providers.tf
	@cp $(FLOCI_OVERLAY) components/terraform/$(COMPONENT)/floci-provider.tf
	@echo "==> planning $(COMPONENT) in $(STACK) against Floci"
	@AWS_ACCESS_KEY_ID=test AWS_SECRET_ACCESS_KEY=test AWS_REGION=us-east-1 \
	  AWS_ENDPOINT_URL=http://localhost:4566 \
	  atmos terraform plan $(COMPONENT) -s $(STACK)
