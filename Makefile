# Catalog developer tasks. Components are JIT-vendored (never committed) and the
# catalog-wide version overlay is applied after each pull.

OVERLAY     := mixins/catalog-versions.tf
COMPONENTS  := $(notdir $(patsubst %/,%,$(wildcard components/terraform/*/)))

.PHONY: help vendor lint validate

help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | \
	  awk 'BEGIN{FS=":.*?## "}{printf "  %-12s %s\n", $$1, $$2}'

vendor: ## JIT-vendor every component and apply the version overlay
	@for c in $(COMPONENTS); do \
	  echo "==> vendoring $$c"; \
	  atmos vendor pull -c $$c; \
	  cp $(OVERLAY) components/terraform/$$c/catalog-versions.tf; \
	done

lint: ## Run the deterministic version-policy lint
	@./scripts/check-versions.sh

validate: ## Validate Atmos stacks
	@atmos validate stacks
