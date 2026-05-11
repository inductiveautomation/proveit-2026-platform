# ProveIt Platform Management
# Usage: make help

SHELL := /bin/bash
.DEFAULT_GOAL := help

# Colors (use with printf)
CYAN := \033[36m
GREEN := \033[32m
YELLOW := \033[33m
RED := \033[31m
BOLD := \033[1m
RESET := \033[0m

# Contexts
CTX_DEV := proveit:proveit-dev
CTX_STG := proveit:proveit-stg
CTX_PRD := proveit:proveit-prd

# AWS Profile
AWS_PROFILE := proveit

#---------------------------------------------------------------------------
# Help
#---------------------------------------------------------------------------
.PHONY: help
help: ## Show this help
	@printf "\n"
	@printf "$(BOLD)ProveIt Platform Management$(RESET)\n"
	@printf "\n"
	@printf "$(BOLD)Usage:$(RESET) make $(CYAN)<target>$(RESET) [ENV=dev|stg|prd] [SITE=site1|site2|...]\n"
	@printf "\n"
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  $(CYAN)%-20s$(RESET) %s\n", $$1, $$2}'
	@printf "\n"

#---------------------------------------------------------------------------
# AWS
#---------------------------------------------------------------------------
.PHONY: login
login: ## Login to AWS SSO (proveit profile)
	@printf "$(CYAN)Logging into AWS SSO...$(RESET)\n"
	@aws sso login --profile $(AWS_PROFILE)
	@printf "$(GREEN)✓ Logged in$(RESET)\n"

.PHONY: whoami
whoami: ## Show current AWS identity
	@aws sts get-caller-identity --profile $(AWS_PROFILE) 2>/dev/null \
		|| (printf "$(RED)Not logged in. Run: make login$(RESET)\n" && exit 1)

#---------------------------------------------------------------------------
# ArgoCD Applications
#---------------------------------------------------------------------------
.PHONY: apps apps-dev apps-stg apps-prd
apps: ## List all ArgoCD applications
	@kubectl get applications -n argocd -o wide

apps-dev: ## List dev applications
	@kubectl get applications -n argocd -l env=dev -o wide

apps-stg: ## List stg applications
	@kubectl get applications -n argocd -l env=stg -o wide

apps-prd: ## List prd applications
	@kubectl get applications -n argocd -l env=prd -o wide

#---------------------------------------------------------------------------
# Site Status
#---------------------------------------------------------------------------
.PHONY: status
status: _check-aws _check-env _check-site ## Show site status (ENV=dev|stg|prd SITE=site1)
	@printf "$(BOLD)Application:$(RESET)\n"
	@kubectl get application $(SITE)-$(ENV) -n argocd -o wide 2>/dev/null \
		|| printf "  $(YELLOW)Application not found$(RESET)\n"
	@printf "\n"
	@printf "$(BOLD)Pods:$(RESET)\n"
	@kubectl get pods -n $(SITE) --context $(CTX_$(shell echo $(ENV) | tr a-z A-Z)) 2>/dev/null \
		|| printf "  $(YELLOW)Namespace not found$(RESET)\n"

#---------------------------------------------------------------------------
# Restart Site
#---------------------------------------------------------------------------
.PHONY: restart
restart: _check-aws _check-env _check-site ## Restart all gateways in a site (ENV=dev|stg|prd SITE=site1)
	@printf "$(CYAN)Restarting all statefulsets in $(SITE) ($(ENV))...$(RESET)\n"
	@kubectl rollout restart statefulset -n $(SITE) --context $(CTX_$(shell echo $(ENV) | tr a-z A-Z))
	@printf "$(GREEN)✓ Restart initiated$(RESET)\n"

#---------------------------------------------------------------------------
# Decommission Site
#---------------------------------------------------------------------------
.PHONY: decommission
decommission: _check-aws _check-env _check-site _confirm-decommission ## Cleanup after site config removed (ENV=dev|stg|prd SITE=site1)
	@printf "\n"
	@printf "$(CYAN)Step 1/2: Removing finalizer from Application...$(RESET)\n"
	@kubectl patch application $(SITE)-$(ENV) -n argocd --type=json \
		-p='[{"op": "remove", "path": "/metadata/finalizers"}]' 2>/dev/null \
		&& printf "$(GREEN)  ✓ Finalizer removed$(RESET)\n" \
		|| printf "$(YELLOW)  ⊘ Application already deleted or no finalizer$(RESET)\n"
	@printf "\n"
	@printf "$(CYAN)Step 2/2: Deleting namespace...$(RESET)\n"
	@kubectl delete namespace $(SITE) --context $(CTX_$(shell echo $(ENV) | tr a-z A-Z)) 2>/dev/null \
		&& printf "$(GREEN)  ✓ Namespace deleted$(RESET)\n" \
		|| printf "$(YELLOW)  ⊘ Namespace not found$(RESET)\n"
	@printf "\n"
	@printf "$(GREEN)$(BOLD)Decommission complete.$(RESET)\n"

#---------------------------------------------------------------------------
# Reset Site Data
#---------------------------------------------------------------------------
.PHONY: reset-site
reset-site: _check-aws _check-env _check-site _confirm-reset ## Delete data PVCs and statefulsets to force fresh reprovision (ENV=dev|stg|prd SITE=site1)
	@CTX=$(CTX_$(shell echo $(ENV) | tr a-z A-Z)); \
	printf "\n$(CYAN)Step 1/2: Deleting data PVCs in $(SITE) ($(ENV))...$(RESET)\n"; \
	pvcs=$$(kubectl get pvc -n $(SITE) --context $$CTX -o name 2>/dev/null | grep "^persistentvolumeclaim/data-"); \
	if [ -z "$$pvcs" ]; then \
		printf "  $(YELLOW)No data PVCs found$(RESET)\n"; \
	else \
		for pvc in $$pvcs; do \
			kubectl delete $$pvc -n $(SITE) --context $$CTX --wait=false; \
		done; \
		printf "  $(GREEN)✓ Data PVCs deleted$(RESET)\n"; \
	fi; \
	printf "\n$(CYAN)Step 2/2: Deleting statefulsets in $(SITE) ($(ENV))...$(RESET)\n"; \
	kubectl delete statefulsets --all -n $(SITE) --context $$CTX 2>/dev/null \
		&& printf "  $(GREEN)✓ StatefulSets deleted$(RESET)\n" \
		|| printf "  $(YELLOW)No statefulsets found$(RESET)\n"; \
	printf "\n$(GREEN)$(BOLD)Reset complete. ArgoCD will reprovision the site.$(RESET)\n"

#---------------------------------------------------------------------------
# Validation helpers
#---------------------------------------------------------------------------
.PHONY: _check-env _check-site _check-aws _confirm-decommission _confirm-reset

_check-aws:
	@aws sts get-caller-identity --profile $(AWS_PROFILE) >/dev/null 2>&1 \
		|| (printf "$(RED)$(BOLD)Error: Not logged into AWS$(RESET)\n" \
		&& printf "Run: $(CYAN)make login$(RESET)\n" && exit 1)

_check-env:
ifndef ENV
	$(error ENV is required. Use: make <target> ENV=dev|stg|prd)
endif
ifeq ($(filter $(ENV),dev stg prd),)
	$(error ENV must be dev, stg, or prd)
endif

_check-site:
ifndef SITE
	$(error SITE is required. Use: make <target> SITE=site1)
endif

_confirm-decommission:
	@printf "\n"
	@printf "$(RED)$(BOLD)⚠ DECOMMISSION $(SITE) in $(ENV)$(RESET)\n"
	@printf "\n"
	@printf "$(YELLOW)Run this AFTER reverting/removing the site config files.$(RESET)\n"
	@printf "\n"
	@printf "This will:\n"
	@printf "  1. Remove Application finalizer (unsticks deletion)\n"
	@printf "  2. Delete the $(SITE) namespace (cleans up resources)\n"
	@printf "\n"
	@read -p "Type '$(SITE)-$(ENV)' to confirm: " confirm && [ "$$confirm" = "$(SITE)-$(ENV)" ] \
		|| (printf "$(RED)Aborted$(RESET)\n" && exit 1)

_confirm-reset:
	@printf "\n"
	@printf "$(RED)$(BOLD)⚠ RESET $(SITE) in $(ENV)$(RESET)\n"
	@printf "\n"
	@printf "This will:\n"
	@printf "  1. Delete all data PVCs (gateway state will be lost)\n"
	@printf "  2. Delete all statefulsets (pods will be terminated)\n"
	@printf "\n"
	@printf "$(YELLOW)ArgoCD will recreate statefulsets with fresh volumes.$(RESET)\n"
	@printf "\n"
	@read -p "Type '$(SITE)-$(ENV)' to confirm: " confirm && [ "$$confirm" = "$(SITE)-$(ENV)" ] \
		|| (printf "$(RED)Aborted$(RESET)\n" && exit 1)
