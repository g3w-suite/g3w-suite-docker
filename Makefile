.DEFAULT_GOAL := help

##
# Ensure: "Docker Desktop > Resources > WSL Integration"
##
ifeq ($(OS), Windows_NT)
  $(error make.exe not supported, please try again within a WSL shell: https://docs.docker.com/desktop/wsl/#enabling-docker-support-in-wsl-2-distros)
endif


##
# Set ENV when running: "make dev" or "make prod"
##
ifneq ($(filter dev prod,$(MAKECMDGOALS)),)
  ENV := $(firstword $(filter dev prod,$(MAKECMDGOALS)))
endif

##
# Read ENV from running container label: "com.g3wsuite.env_mode"
##
ifeq ($(ENV),)
  ENV := $(shell docker ps --filter "label=com.docker.compose.service=g3w-suite" --format '{{.Label "com.g3wsuite.env_mode"}}' 2>/dev/null | head -1)
endif

##
# Force ENV to lowercase
##
ENV := $(shell echo $(ENV) | tr '[:upper:]' '[:lower:]')

##
# Fallback to "prod" ("make reload")
##
ifeq ($(and $(filter reload,$(MAKECMDGOALS)),$(if $(ENV),,1)),1)
  ENV := prod
endif

##
# Check ENV (skipped for targets: "", "help", "build", "docker-image", "deploy")
##
ifeq ($(and $(MAKECMDGOALS),$(filter-out help build docker-image deploy,$(MAKECMDGOALS)),$(if $(ENV),,1)),1)
  $(error ENV is not set.)
endif

$(info )
$(info $(if $(filter dev,$(ENV)),[33m🛠️  DEV,[31m🚀 PROD)[0m environment)
$(info )

##
# Delegate builds to buildx (for better performance)
##
export COMPOSE_BAKE=true

##
# ENV = { dev | prod }
# Load the environment-specific overrides into Make's environment so Docker
# Compose receives only .env as its --env-file. Multiple --env-file paths are
# stored by Compose as a comma-separated label, which VS Code Container Tools
# incorrectly treats as one path when starting or restarting a project.
##
ifneq ($(wildcard .env.$(ENV)),)
  # Include the overrides so Make expands them when preparing Docker Compose.
  include .env.$(ENV)
  # Export only valid variable names so Compose can resolve substitutions from
  # the environment without registering .env.dev as a second env-file path.
  export $(shell sed -n 's/^\([A-Za-z_][A-Za-z0-9_]*\)=.*/\1/p' .env.$(ENV))
endif

# Keep a single env-file label for compatibility with Container Tools actions.
DOCKER_COMPOSE := docker compose --env-file .env -f docker-compose.yml

G3W_SUITE:= docker compose exec g3w-suite

##
# DEV MODE: symlink `G3WSUITE_LOCAL_CODE_PATH` → `./code`
##
ifeq ($(ENV),dev)
ifneq ($(MAKECMDGOALS),build)
  G3WSUITE_LOCAL_CODE_PATH := $(shell grep -E '^G3WSUITE_LOCAL_CODE_PATH=' .env.dev 2>/dev/null | cut -d'=' -f2- | tr -d '[:space:]')
  WEBGIS_DOCKER_SHARED_VOLUME := $(shell grep -E '^WEBGIS_DOCKER_SHARED_VOLUME=' .env.dev 2>/dev/null | cut -d'=' -f2- | tr -d '[:space:]')
  $(shell rm ./code/plugins)
  $(shell rm -rf ./code)
  $(info $(shell command -v wslpath >/dev/null && cmd.exe /c "mklink /J $$(wslpath -aw "./code") $$(wslpath -aw "$(G3WSUITE_LOCAL_CODE_PATH)")" || ln -s "$(G3WSUITE_LOCAL_CODE_PATH)" ./code))
  $(info $(shell command -v wslpath >/dev/null && cmd.exe /c "mklink /J $$(wslpath -aw "./code/plugins") $$(wslpath -aw "$(WEBGIS_DOCKER_SHARED_VOLUME)/plugins")" || ln -s "$(WEBGIS_DOCKER_SHARED_VOLUME)/plugins" ./code/plugins))
endif
endif

##
# 💡 Show available targets
#
# make help
##
help:
	@echo "\nUsage: make [target] ENV={dev|prod}\n"
	@echo "Available targets:\n"
	@awk '/^##?[[:space:]]/{sub(/^##?[[:space:]]/,""); h=h $$0 "\n"; next} /^[a-zA-Z0-9%_-]+:/ && $$0 !~ /^[a-zA-Z0-9%_-]+:=/{if(h){t=$$1; sub(/:.*/,"",t); if(t!="help"){sub(/\n+$$/,"",h); gsub(/\n/,"\n                     ",h); printf "\033[36m%-20s\033[0m %s\n\n",t,h}}; h=""; next} /^\t/{h=""}' $(MAKEFILE_LIST)

##
# 🧙 Interactive setup wizard (copies .env.example → .env, configures variables, starts containers)
#
# make deploy
##
deploy:
	@bash ./scripts/makefile/deploy.sh

##
# 🔄 Recreate containers (DEV environment)
#
# make dev
# make dev reload
##
dev: reload

##
# 🔄 Recreate containers (PROD environment)
#
# make prod
# make prod reload
##
prod: reload

##
# 🔄 Recreate containers
#
# make reload
##
reload:
	$(DOCKER_COMPOSE) up -d --force-recreate --remove-orphans $(if $(filter dev,$(ENV)),--build) $(SERVICE)
ifeq ($(ENV),dev)
	docker image prune -f
endif

##
# 🔑 SSH login
#
# make run-g3w-suite
# make run-postgis
##
run-%:
	$(DOCKER_COMPOSE) start $*
	$(DOCKER_COMPOSE) exec $* bash

##
# 🚨 Nukes your database and reloads demo data
#
# make db-reset
##
db-reset:
	$(DOCKER_COMPOSE) up -d
	$(G3W_SUITE) bash -c 'rm -rf /shared-volume/cache'
	$(G3W_SUITE) bash -c 'rm -rf /shared-volume/__pycache__'
	$(G3W_SUITE) bash -c 'rm -f /shared-volume/build_done'
	$(G3W_SUITE) bash -c 'rm -f /shared-volume/setup_done'
	$(G3W_SUITE) bash -c 'rm -f /shared-volume/.secret_key'
	$(DOCKER_COMPOSE) up -d --force-recreate
	ENV=$(ENV) ID=demo ./scripts/makefile/db-restore.sh

##
# 📥 Backup database
#
# make db-backup ID=name
##
db-backup:
	ENV=$(ENV) ./scripts/makefile/db-backup.sh

##
# 📤 Restore database
#
# make db-restore ID=name
##
db-restore:
	$(DOCKER_COMPOSE) up -d --force-recreate
	ENV=$(ENV) ./scripts/makefile/db-restore.sh

##
# 🔐 Run certbot
#
# make renew-ssl
##
renew-ssl:
	ENV=$(ENV) ./scripts/makefile/renew-ssl.sh
	$(DOCKER_COMPOSE) up -d nginx --force-recreate

##
# 🧠 Memory profiling with memray (live attach to running gunicorn worker)
#
# make memray
##
memray:
	docker compose exec -it g3w-suite bash -c "/scripts/makefile/memray.sh"

##
# 🚀 Stress test with oha (2 simultaneous connections, 200 total requests)
#
# make stress
##
stress:
	@echo "Running stress test with Oha (2 simultaneous connections, 200 total requests)..."
	docker run --rm -it --network=g3w-suite-docker_internal ghcr.io/hatoo/oha -c 2 -n 200 http://g3w-suite:8000/

.PHONY: build

##
# 🏢 Build the G3W Suite image without starting containers
#
# NO_CACHE=True: disables Docker cache for the entire build.
# SUITE_NO_CACHE=True: disables the cache only for the "suite" build target.
#
# make build
# make build NO_CACHE=True
# make build SUITE_NO_CACHE=True
# Build with a specific image tag and g3w-admin branch:
# make build ENV=prod TAG_IMAGE=v4.0.x G3W_SUITE_BRANCH=v4.0.x
##
build:
ifeq ($(SUITE_NO_CACHE),True)
	bash -o pipefail -c '$(DOCKER_COMPOSE) build --print g3w-suite | docker buildx bake -f - --load --set g3w-suite.no-cache-filter=suite $(if $(filter True,$(NO_CACHE)),--no-cache) g3w-suite'
else
	$(DOCKER_COMPOSE) build $(if $(filter True,$(NO_CACHE)),--no-cache) g3w-suite
endif