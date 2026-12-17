.DEFAULT_GOAL := help
SHELL := /bin/bash

.PHONY: help init up down logs ps tenant tenants drop backup backup-all restore monitor lint

help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | \
		awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-12s\033[0m %s\n", $$1, $$2}'

init: ## Generate .env and config/odoo.conf with random secrets
	@./scripts/init.sh

up: ## Start the stack
	docker compose up -d

down: ## Stop the stack (data is kept)
	docker compose down

logs: ## Follow Odoo logs
	docker compose logs -f odoo

ps: ## Show container status
	docker compose ps

# LANG is read only from the command line: every shell exports its own LANG
# (C.UTF-8, en_US.UTF-8...), which is not an Odoo language code.
TENANT_LANG = $(if $(filter command line,$(origin LANG)),$(LANG),en_US)

tenant: ## Create a tenant: make tenant NAME=acme [MODULES=sale,account] [LANG=es_ES]
	@./scripts/tenant.sh create "$(NAME)" "$(or $(MODULES),base)" "$(TENANT_LANG)"

tenants: ## List tenants
	@./scripts/tenant.sh list

drop: ## Delete a tenant: make drop NAME=acme
	@./scripts/tenant.sh drop "$(NAME)"

backup: ## Back up one tenant: make backup NAME=acme
	@./scripts/backup.sh "$(NAME)"

backup-all: ## Back up every tenant
	@./scripts/backup.sh --all

restore: ## make restore NAME=acme DUMP=path.dump [FILESTORE=path.tar.gz]
	@./scripts/restore.sh "$(NAME)" "$(DUMP)" "$(FILESTORE)"

monitor: ## Run the health checks once
	@./scripts/monitor.sh

lint: ## Run shellcheck and yamllint
	shellcheck -x scripts/*.sh
	yamllint .
